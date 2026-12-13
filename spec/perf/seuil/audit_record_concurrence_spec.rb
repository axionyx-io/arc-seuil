# frozen_string_literal: true

require "rails_helper"

# SECU-06 (lot 3, PERF-01) : des écritures concurrentes dans des transactions englobantes (arrivées simultanées au
# kiosque) gardent une chaîne d'empreintes intacte et ne s'interbloquent pas. Hors transaction de test : chaque fil a
# sa propre connexion, comme les fils Puma (4 fils : le pool de test compte 5 connexions). Le journal étant en ajout seul,
# l'entité de ce test reste en base : il tourne donc avec les specs :perf, dans l'étape dédiée de bin/ci (processus
# séparé, après la suite principale ; la suite suivante recharge le schéma d'une base non vide).
RSpec.describe Seuil::Audit, ".record (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:tenant) { create(:tenant, name: "Concurrence #{SecureRandom.hex(3)}", slug: "concurrence-#{SecureRandom.hex(4)}") }

  after { ActsAsTenant.with_tenant(tenant) { Visitor.where(last_name: "Concurrence").delete_all } }

  it "garde la chaîne intacte et sans attente bloquante pour 4 fils qui écrivent dans leurs transactions" do
    tenant
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    threads = Array.new(4) do |i|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          10.times do |j|
            ActsAsTenant.with_tenant(tenant) do
              ActiveRecord::Base.transaction do
                visitor = Visitor.create!(last_name: "Concurrence", first_name: "F#{i}-#{j}")
                described_class.record("settings.changed", actor: "test", subject: tenant, after: { "n" => "#{i}-#{j}" })
                sleep 0.01 # du travail entre deux événements de la même transaction
                described_class.record("settings.changed", actor: "test", subject: tenant, after: { "visitor" => visitor.id })
              end
            end
          end
        end
      end
    end
    threads.each(&:join)
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    result = described_class.verify(tenant)
    expect(result).to include(ok: true, truncated: false)
    expect(result[:count]).to be >= 80
    expect(elapsed).to be < 5 # aucune attente jusqu'à une expiration de verrou
  end

  # G5 SECU-06, MEDIUM 1 : une transaction écrit son audit PUIS verrouille une ligne (série modifiée), une autre
  # verrouille cette ligne PUIS écrit son audit (arrivée au kiosque). Avec un verrou de chaîne pris dès l'écriture,
  # c'était un interblocage invisible d'InnoDB (5 s puis erreur) ; l'audit écrit en fin de transaction l'évite.
  # Une transaction de l'entité dans son propre fil (sa propre connexion) ; les erreurs sont collectées.
  def in_transaction_thread(errors, on: tenant)
    Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        ActsAsTenant.with_tenant(on) { ActiveRecord::Base.transaction { yield } }
      end
    rescue StandardError => e
      errors << e.class.name
    end
  end

  it "ne s'interbloque pas quand deux transactions prennent audit et verrou de ligne en ordre inverse" do
    row = ActsAsTenant.with_tenant(tenant) { Visitor.create!(last_name: "Concurrence", first_name: "Ligne") }
    errors = Queue.new
    gate = Queue.new
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    first = in_transaction_thread(errors) do
      described_class.record("visit.updated", actor: "test", subject: tenant, after: { "ordre" => "audit puis ligne" })
      gate << :audit_written
      sleep 0.3 # l'autre transaction prend la ligne pendant ce temps
      Visitor.lock.find(row.id).touch
    end
    gate.pop
    second = in_transaction_thread(errors) do
      Visitor.lock.find(row.id).touch
      sleep 0.5 # la première transaction attend la ligne
      described_class.record("check_in.arrived", actor: "test", subject: tenant, after: { "ordre" => "ligne puis audit" })
    end
    [ first, second ].each(&:join)
    expect(Array.new(errors.size) { errors.pop }).to eq([])
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 3
    expect(described_class.verify(tenant)).to include(ok: true)
  end

  # G5 SECU-06, MEDIUM 2 : deux entités neuves écrivent en même temps ; chacune verrouille sa propre ligne d'ancre
  # (créée avec l'entité), sans verrou d'intervalle partagé : aucun interblocage, deux chaînes intactes.
  it "laisse deux entités neuves écrire en parallèle sans interblocage" do
    tenants = Array.new(2) { |i| create(:tenant, name: "Neuve #{i} #{SecureRandom.hex(2)}", slug: "neuve-#{i}-#{SecureRandom.hex(3)}") }
    errors = Queue.new
    threads = tenants.flat_map do |each_tenant|
      Array.new(2) do |n|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            ActsAsTenant.with_tenant(each_tenant) do
              10.times do |j|
                ActiveRecord::Base.transaction do
                  described_class.record("settings.changed", actor: "test", subject: each_tenant, after: { "n" => "#{n}-#{j}" })
                end
              end
            end
          rescue StandardError => e
            errors << e.class.name
          end
        end
      end
    end
    threads.each(&:join)
    expect(Array.new(errors.size) { errors.pop }).to eq([])
    expect(tenants.map { |t| described_class.verify(t).slice(:ok, :count) }).to all(eq(ok: true, count: 20))
  end

  # Contre-G5 SECU-06 : T1 écrit [entité, globale], T2 [globale, entité] ; le vidage trié prend les ancres dans le même
  # ordre pour les deux : aucun interblocage entre chaînes.
  it "ne s'interbloque pas quand deux transactions écrivent deux chaînes dans l'ordre inverse" do
    AuditAnchor.ensure_global! # ancre globale créée hors concurrence, comme à l'installation (seeds)
    errors = Queue.new
    threads = Array.new(4) do |i|
      in_transaction_thread(errors) do
        chains = [ tenant, nil ]
        chains.reverse! if i.odd?
        chains.each { |chain| described_class.record("settings.changed", actor: "test", tenant: chain, after: { "n" => i }) }
        sleep 0.05
      end
    end
    threads.each(&:join)
    expect(Array.new(errors.size) { errors.pop }).to eq([])
    expect([ described_class.verify(tenant)[:ok], described_class.verify(nil)[:ok] ]).to eq([ true, true ])
  end

  # Base neuve sans ancre globale (schéma chargé sans seeds), premier événement global écrit dans une
  # transaction : l'ancre est créée avant toute lecture verrouillante, sans attente de verrou (50 s auparavant).
  it "écrit le premier événement global d'une base sans ancre globale, sans attendre de verrou" do
    AuditAnchor.where(tenant_id: nil).delete_all
    errors = Queue.new
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    in_transaction_thread(errors) { described_class.record("user.relinked", actor: "directory", tenant: nil) }.join
    expect(Array.new(errors.size) { errors.pop }).to eq([])
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
    expect(AuditAnchor.where(tenant_id: nil).count).to eq(1)
  end
end
