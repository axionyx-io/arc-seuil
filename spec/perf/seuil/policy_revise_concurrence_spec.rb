# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-07, KIO-05, V2 point 15. Contrôle du code de a9999f5e par Axionyx (majeur 2) : le refus
# « version remplacée » (409) se contournait par deux écritures simultanées sur la même version, la seconde faisant
# naître une version à partir d'un texte périmé. Hors transaction de test (chaque fil a sa connexion, comme des fils
# Puma) : quatre révisions simultanées de la même version n'en font naître qu'UNE suivante ; les autres reçoivent
# Policy::Superseded, jamais une autre erreur, et rien d'elles ne reste. Étape « hors transaction » de bin/ci (:perf).
# Revue de e8f3d51d (c7) : quatre « Remettre en vigueur » simultanés de la même ancienne version : un seul nouveau numéro.
RSpec.describe Policy, "#revise! (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:suffix) { SecureRandom.hex(4) }
  let(:tenant) { create(:tenant, name: "Règlement #{suffix}", slug: "reglement-#{suffix}") }
  let(:doc) { ->(text) { { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text } ] } ] } } }

  def race(policy_id, threads, round)
    gate = Queue.new
    outcomes = Queue.new
    workers = Array.new(threads) do |i|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ActsAsTenant.with_tenant(tenant) do
            policy = described_class.find(policy_id) # lue AVANT la course, comme l'écran ouvert de chaque administrateur
            gate.pop
            ActiveRecord::Base.transaction { policy.revise!(body_doc_i18n: { "fr" => doc.("Tour #{round}, texte du fil #{i} #{suffix}") }) }
            outcomes << :revised
          rescue Policy::Superseded
            outcomes << :superseded
          rescue StandardError => e
            outcomes << e.class.name
          end
        end
      end
    end
    Timeout.timeout(5) { Thread.pass until workers.all? { |worker| worker.status == "sleep" } }
    threads.times { gate << true }
    workers.each(&:join)
    Array.new(threads) { outcomes.pop }
  end

  it "ne fait naître qu'une version pour quatre révisions simultanées de la même version, sur 10 tours" do
    current = ActsAsTenant.with_tenant(tenant) { create(:policy, kind: "internal", version: 1, active: true) }
    10.times do |round|
      expect(race(current.id, 4, round).tally).to eq(revised: 1, superseded: 3)
      current = ActsAsTenant.with_tenant(tenant) { described_class.where(kind: "internal").order(:version).last }
      expect(current.version).to eq(round + 2)
    end
    ActsAsTenant.with_tenant(tenant) do
      expect(described_class.where(kind: "internal").pluck(:version).sort).to eq((1..11).to_a) # aucune version née d'un refus
      expect(described_class.where(kind: "internal", active: true).count).to eq(1)
    end
  end

  def race_restore(old_id, working_id)
    gate = Queue.new
    outcomes = Queue.new
    workers = Array.new(4) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ActsAsTenant.with_tenant(tenant) do
            policy = described_class.find(old_id)
            gate.pop
            policy.restore!(working: working_id)
            outcomes << :restored
          rescue Policy::Stale
            outcomes << :stale
          rescue StandardError => e
            outcomes << e.class.name
          end
        end
      end
    end
    Timeout.timeout(5) { Thread.pass until workers.all? { |worker| worker.status == "sleep" } }
    4.times { gate << true }
    workers.each(&:join)
    Array.new(4) { outcomes.pop }
  end

  it "c7 : quatre « Remettre en vigueur » simultanés ne font naître qu'une version" do
    old, working = ActsAsTenant.with_tenant(tenant) do
      [ create(:policy, kind: "internal", version: 1, active: false), create(:policy, kind: "internal", version: 2, active: true) ]
    end
    expect(race_restore(old.id, working.public_id).tally).to eq(restored: 1, stale: 3)
    ActsAsTenant.with_tenant(tenant) do
      expect(described_class.where(kind: "internal").pluck(:version, :active).sort).to eq([ [ 1, false ], [ 2, false ], [ 3, true ] ])
    end
  end
end
