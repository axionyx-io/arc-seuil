# frozen_string_literal: true

require "rails_helper"

# SECU-06 (relecture de 22f47cb par Axionyx) : une action VALIDÉE ne peut jamais perdre sa trace d'audit. Le vidage de
# la file est un before_commit : les lignes d'audit sont écrites DANS la transaction de l'action, avant son COMMIT ;
# une file ne survit donc qu'à une transaction jamais validée, la seule que Seuil::Audit.discard_pending! jette.
# Hors transaction de test (étape dédiée de bin/ci) : vrai COMMIT, ordre SQL observé, lecture par une autre connexion.
RSpec.describe Seuil::Audit, ".record (atomicité)", :perf do
  self.use_transactional_tests = false

  let(:tenant) { create(:tenant, name: "Atomicité #{SecureRandom.hex(3)}", slug: "atomicite-#{SecureRandom.hex(4)}") }

  after { ActsAsTenant.with_tenant(tenant) { Visitor.where(last_name: %w[Validé Annulé]).delete_all } }

  # Instructions SQL de la connexion pendant le bloc, dans l'ordre d'exécution.
  def statements
    sql = []
    callback = ->(*, payload) { sql << payload[:sql].squish unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    sql
  end

  # Lecture par une AUTRE connexion (autre fil) : seul ce qui est validé y est visible.
  def committed_in_other_connection(conditions = {})
    Thread.new { ActiveRecord::Base.connection_pool.with_connection { ActsAsTenant.with_tenant(tenant) { Visitor.where(conditions).count } } }.value
  end

  it "écrit l'événement et l'ancre dans la transaction de l'action, avant son COMMIT, et ne laisse aucune file" do
    tenant
    visitor = nil
    sql = statements do
      ActsAsTenant.with_tenant(tenant) do
        ActiveRecord::Base.transaction do
          visitor = Visitor.create!(last_name: "Validé")
          described_class.record("settings.changed", actor: "test", subject: tenant)
        end
      end
    end
    action = sql.index { |s| s.start_with?("INSERT INTO `visitors`") }
    audit = sql.index { |s| s.start_with?("INSERT INTO `audit_events`") }
    anchor = sql.index { |s| s.start_with?("UPDATE `audit_anchors`") }
    commit = sql.index("COMMIT")
    expect([ action, audit, anchor, commit ]).to all(be_an(Integer))
    expect(action < audit && audit < anchor && anchor < commit).to be(true), sql.join("\n")
    expect(sql[action..commit].count { |s| s == "COMMIT" || s.start_with?("BEGIN") }).to eq(1) # une seule transaction
    expect(Thread.current[:seuil_audit_buffers].to_h.values.flatten).to eq([])
    expect(committed_in_other_connection(id: visitor.id)).to eq(1)
    expect(CrossTenant::AuditTrail.events_for(tenant).map(&:action)).to include("settings.changed")
  end

  it "n'enregistre pas l'action quand l'écriture de son audit échoue au moment du COMMIT (aucune action sans audit)" do
    tenant
    before = committed_in_other_connection
    allow(AuditAnchor).to receive(:locked_for).and_raise(ActiveRecord::StatementInvalid, "panne de l'ancre")
    expect do
      ActsAsTenant.with_tenant(tenant) do
        ActiveRecord::Base.transaction do
          Visitor.create!(last_name: "Annulé")
          described_class.record("settings.changed", actor: "test", subject: tenant)
        end
      end
    end.to raise_error(ActiveRecord::StatementInvalid, /panne/)
    expect(committed_in_other_connection).to eq(before)
    expect(Thread.current[:seuil_audit_buffers].to_h.values.flatten).to eq([])
  end
end
