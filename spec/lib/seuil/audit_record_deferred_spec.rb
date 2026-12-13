# frozen_string_literal: true

require "rails_helper"

# SECU-06 (contre-G5) : un événement enregistré dans une transaction applicative est écrit juste avant sa validation.
# Il n'est jamais écrit si la transaction (ou son savepoint) est annulée, il est TOUJOURS écrit si un savepoint validé
# remonte à une racine validée (sinon ce serait un audit perdu), un échec au vidage annule l'opération, et le vidage
# prend les chaînes dans un ordre fixe (globale, puis entités par id).
RSpec.describe Seuil::Audit, ".record (deferred)" do
  let(:acme) { create(:tenant, :acme) }

  def actions(tenant = acme) = CrossTenant::AuditTrail.events_for(tenant).map(&:action)

  # Unité de travail interrompue (requête coupée en pleine transaction, fil de Puma réutilisé ; vu en CI le 02/11 :
  # clé étrangère violée par l'entité d'un exemple annulé) : sa file restait attachée au fil et à la connexion, et la
  # validation suivante sur ce fil l'écrivait, attestant une action jamais validée. L'exécuteur de Rails la jette à la
  # fin de chaque requête ou tâche, et le signale sans donnée personnelle.
  it "ne laisse jamais une file d'une unité de travail interrompue être écrite par la suivante" do
    ghost = Tenant.new(id: 999_999, name: "Disparue", slug: "disparue")
    logged = []
    allow(Rails.logger).to receive(:warn) { |line| logged << line }
    Rails.application.executor.wrap do
      connection = AuditEvent.connection
      stale = { transaction: Object.new, entries: [ [ ghost, { action: "settings.changed", actor_label: "test" } ] ] }
      (Thread.current[:seuil_audit_buffers] ||= {})[connection.object_id] = [ stale ]
    end
    expect(Thread.current[:seuil_audit_buffers].to_h.values.flatten).to eq([])
    line = logged.grep(/audit\.discarded/).first
    expect(line).to include('"entries":1')
    expect(line).not_to include("Disparue")
    ActsAsTenant.with_tenant(acme) do
      ActiveRecord::Base.transaction { described_class.record("site.updated", actor: "test", subject: acme) }
    end
    expect(actions).to include("site.updated")
    expect(described_class.verify(acme)).to include(ok: true)
  end

  it "n'écrit rien quand la transaction est annulée" do
    ActsAsTenant.with_tenant(acme) do
      ActiveRecord::Base.transaction do
        described_class.record("settings.changed", actor: "test", subject: acme)
        raise ActiveRecord::Rollback
      end
    end
    expect(actions).not_to include("settings.changed")
  end

  it "écrit l'événement d'un savepoint validé au commit de la racine, et oublie celui d'un savepoint annulé" do
    ActsAsTenant.with_tenant(acme) do
      ActiveRecord::Base.transaction do
        ActiveRecord::Base.transaction(requires_new: true) { described_class.record("site.updated", actor: "test", subject: acme) }
        ActiveRecord::Base.transaction(requires_new: true) do
          described_class.record("site.deleted", actor: "test", subject: acme)
          raise ActiveRecord::Rollback
        end
        expect(actions).not_to include("site.updated") # pas encore : écrit juste avant la validation de la racine
      end
    end
    expect(actions).to include("site.updated")
    expect(actions).not_to include("site.deleted")
    expect(described_class.verify(acme)).to include(ok: true)
  end

  it "annule l'opération si l'écriture de l'audit échoue au vidage (fail-closed)" do
    allow(AuditAnchor).to receive(:locked_for).and_raise(ActiveRecord::StatementInvalid, "panne")
    expect do
      ActsAsTenant.with_tenant(acme) do
        ActiveRecord::Base.transaction do
          Visitor.create!(last_name: "Annulé")
          described_class.record("settings.changed", actor: "test", subject: acme)
        end
      end
    end.to raise_error(ActiveRecord::StatementInvalid)
    expect(ActsAsTenant.with_tenant(acme) { Visitor.where(last_name: "Annulé").count }).to eq(0)
  end

  it "vide les chaînes dans un ordre fixe : globale d'abord, puis l'entité, quel que soit l'ordre d'appel" do
    ActsAsTenant.with_tenant(acme) do
      ActiveRecord::Base.transaction do
        described_class.record("settings.changed", actor: "test", subject: acme)
        described_class.record("user.relinked", actor: "directory", tenant: nil)
      end
    end
    tenant_event = CrossTenant::AuditTrail.events_for(acme).last
    global_event = CrossTenant::AuditTrail.global_events.last
    expect(global_event.id).to be < tenant_event.id
  end

  it "écrit aussi un événement enregistré PENDANT le vidage, et garde les deux chaînes intactes" do
    nested = false
    allow(AuditAnchor).to receive(:locked_for).and_wrap_original do |original, *args|
      unless nested
        nested = true
        described_class.record("site.updated", actor: "pendant le vidage", tenant: acme, subject: acme)
      end
      original.call(*args)
    end
    ActsAsTenant.with_tenant(acme) do
      ActiveRecord::Base.transaction { described_class.record("settings.changed", actor: "test", subject: acme) }
    end
    expect(actions).to include("settings.changed", "site.updated")
    expect(described_class.verify(acme)).to include(ok: true)
  end

  it "garde deux chaînes intactes avec deux événements chacune, intercalés dans la même transaction" do
    ActsAsTenant.with_tenant(acme) do
      ActiveRecord::Base.transaction do
        described_class.record("settings.changed", actor: "a1", subject: acme)
        described_class.record("user.relinked", actor: "g1", tenant: nil)
        described_class.record("site.updated", actor: "a2", subject: acme)
        described_class.record("user.reactivated", actor: "g2", tenant: nil)
      end
    end
    expect(CrossTenant::AuditTrail.events_for(acme).last(2).map(&:actor_label)).to eq(%w[a1 a2])
    expect(CrossTenant::AuditTrail.global_events.last(2).map(&:actor_label)).to eq(%w[g1 g2])
    expect([ described_class.verify(acme)[:ok], described_class.verify(nil)[:ok] ]).to eq([ true, true ])
  end
end
