# frozen_string_literal: true

require "rails_helper"

RSpec.describe AuditEvent do
  let(:acme) { create(:tenant, :acme) }
  let(:user) { create(:user, login: "b.keller") }

  it "enregistre une chaîne d'empreintes vérifiable par entité (SECU-06)" do
    Current.tenant = acme
    Current.user = user
    Current.ip = "10.0.0.1"
    Current.request_id = "req-1"
    first = Seuil::Audit.record("kiosk.revoked", subject: create(:kiosk), before: { "active" => true }, after: { "active" => false })
    second = Seuil::Audit.record("role.granted", after: { "role" => "host" })

    expect(first.prev_digest).to be_nil
    expect(second.prev_digest).to eq(first.digest)
    expect(first.actor).to eq(user)
    expect(first.actor_label).to eq("b.keller")
    expect(first.before_data).to eq("active" => true)
    expect(Seuil::Audit.verify(acme)).to include(ok: true, count: 2, broken_at: nil)
    raw = described_class.connection.select_value("SELECT after FROM audit_events WHERE id = #{second.id}")
    expect(raw).not_to include("host")
  end

  it "refuse toute mise à jour ou suppression, y compris en SQL direct (triggers MySQL)" do
    event = with_tenant(acme) { Seuil::Audit.record("export.created") }
    with_tenant(acme) do
      expect { event.update!(action: "purge.executed") }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { event.destroy! }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { described_class.connection.execute("UPDATE audit_events SET action = 'purge.executed' WHERE id = #{event.id}") }
        .to raise_error(ActiveRecord::StatementInvalid, /append-only/)
      expect { described_class.connection.execute("DELETE FROM audit_events WHERE id = #{event.id}") }
        .to raise_error(ActiveRecord::StatementInvalid, /append-only/)
      expect(described_class.find(event.id).action).to eq("export.created")
    end
  end

  it "refuse TRUNCATE, DROP et ALTER au compte applicatif (droits DML seulement, ADR-0006)" do
    # Sur une connexion à part : un ordre DDL, même refusé, ferait un commit implicite de la transaction du test.
    conn = described_class.connection_pool.checkout
    expect(conn.pool.db_config.configuration_hash[:username]).to eq(ENV.fetch("SEUIL_DATABASE_USER", "seuil"))
    [ "TRUNCATE TABLE audit_events", "DROP TABLE audit_events", "ALTER TABLE audit_events ADD COLUMN x INT",
      "DROP TRIGGER audit_events_no_delete" ].each do |sql|
      expect { conn.execute(sql) }.to raise_error(ActiveRecord::StatementInvalid, /denied/), sql
    end
  ensure
    described_class.connection_pool.checkin(conn) if conn
  end

  it "tient une ancre hors table et signale une chaîne tronquée (table vidée)" do
    with_tenant(acme) { 3.times { Seuil::Audit.record("export.created") } }
    anchor = AuditAnchor.find_by!(tenant_id: acme.id)
    expect(anchor.events_count).to eq(3)
    expect(anchor.last_digest).to eq(with_tenant(acme) { described_class.chronological.last.digest })
    expect(Seuil::Audit.verify(acme)).to include(ok: true, count: 3, anchored: 3, truncated: false)

    allow(CrossTenant::AuditTrail).to receive(:events_for).with(acme).and_return([]) # table vidée par un privilégié
    expect(Seuil::Audit.verify(acme)).to include(ok: false, count: 0, anchored: 3, truncated: true)
  end

  it "détecte une rupture de chaîne (ligne insérée avec une empreinte incohérente)" do
    with_tenant(acme) { Seuil::Audit.record("export.created") }
    with_tenant(acme) do
      described_class.insert_all([ { tenant_id: acme.id, action: "export.created", occurred_at: Time.current,
                                     prev_digest: "f" * 64, digest: "0" * 64, created_at: Time.current } ])
    end
    result = Seuil::Audit.verify(acme)
    expect(result[:ok]).to be(false)
    expect(result[:count]).to eq(2)
    expect(result[:broken_at]).to be_present
  end

  it "tient une chaîne globale distincte pour les événements sans entité (connexion)" do
    global = Seuil::Audit.record("session.login_failed", actor: "inconnu", tenant: nil, after: { "login" => "x" })
    expect(global.tenant_id).to be_nil
    with_tenant(acme) { Seuil::Audit.record("session.login", actor: user) }
    expect(Seuil::Audit.verify(nil)).to include(ok: true, count: 1, broken_at: nil)
    expect(Seuil::Audit.verify(acme)[:count]).to eq(1)
    with_tenant(acme) { expect(described_class.pluck(:action)).to eq([ "session.login" ]) }
  end

  it "refuse une action hors catalogue" do
    with_tenant(acme) { expect { Seuil::Audit.record("galaxy.conquered") }.to raise_error(ArgumentError) }
  end
end
