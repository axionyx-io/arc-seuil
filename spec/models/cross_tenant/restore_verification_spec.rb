# frozen_string_literal: true

require "rails_helper"
require "rake"

# DISP-05 : contrôle d'une base restaurée (journal, déchiffrement, fichiers), sans donnée personnelle dans le rapport.
RSpec.describe CrossTenant::RestoreVerification do
  let(:acme) { create(:tenant, :acme) }

  let!(:visitor) do
    with_tenant(acme) do
      create(:visitor, first_name: "Marie", last_name: "Curie").tap do |v|
        v.photo.attach(io: StringIO.new("png-bytes"), filename: "p.png", content_type: "image/png")
      end
    end
  end

  # kiosk_releases_immutable : instantané de la tablette figé (V2-18, ADR-0031) ; journey_versions : versions figées (V2-14).
  let(:trigger_names) do
    %w[audit_events_no_update audit_events_no_delete signatures_no_update signatures_no_delete kiosk_releases_immutable
       kiosk_releases_no_delete journey_versions_no_update journey_versions_no_delete]
  end
  let(:extra_objects) { [] }
  # Corps tels que le compte de migration les lirait après seuil:restore:triggers : ceux de db/structure.sql.
  let(:trigger_bodies) { Seuil::StructureTriggers.definitions.to_h { |d| [ d.name, d.body ] } }

  before do
    with_tenant(acme) { Seuil::Audit.record("settings.changed", actor: "test", subject: acme, after: { "n" => 1 }) }
    # Le compte applicatif des tests ne voit pas les triggers dans information_schema (droit TRIGGER) : réponse simulée
    # du compte de migration ; bin/restore-check vérifie la base réelle.
    allow(described_class).to receive(:select_values).with(described_class::TRIGGERS_QUERY).and_return(trigger_names)
    allow(described_class).to receive(:select_values).with(described_class::EXTRA_OBJECTS_QUERY, times: 3).and_return(extra_objects)
    allow(described_class).to receive(:trigger_bodies).and_return(trigger_bodies)
  end


  it "valide une base cohérente : chaînes intactes, attributs déchiffrés, fichiers présents, comptes sans nom" do
    report = described_class.run
    expect(report).to include(ok: true)
    expect(report[:audit][:chains].map { |c| c[:chain] }).to eq([ "(global)", "acme" ])
    expect(report[:triggers]).to include(ok: true, missing: [])
    expect(report[:encryption]).to include(ok: true, failures: 0)
    expect(report[:encryption][:models]).to include("Visitor", "User")
    expect(report[:files]).to include(ok: true, blobs: 1, missing: 0, corrupted: 0)
    expect(report.to_json).not_to include("Curie", "Marie")
  end

  it "échoue si un attribut ne se déchiffre plus (clés différentes) ou si un fichier manque ou a changé" do
    # Charge utile bien formée, chiffrée avec une autre clé (SQL brut : update_all avec un hachage chiffrerait la valeur).
    foreign = ActiveRecord::Encryption::Encryptor.new.encrypt("Curie", key_provider: ActiveRecord::Encryption::DerivedSecretKeyProvider.new("autre-cle"))
    with_tenant(acme) { Visitor.where(id: visitor.id).update_all([ "last_name = ?", foreign ]) } # rubocop:disable Rails/SkipsModelValidations
    blob = ActiveStorage::Blob.last
    blob.update_columns(checksum: "AAAAAAAAAAAAAAAAAAAAAA==") # rubocop:disable Rails/SkipsModelValidations
    report = described_class.run
    expect(report[:ok]).to be(false)
    expect(report[:encryption]).to include(ok: false, failures: 1)
    expect(report[:files]).to include(ok: false, corrupted: 1)
    blob.service.delete(blob.key)
    expect(described_class.files).to include(missing: 1)
  end

  it "échoue si un trigger d'ajout seul manque après la restauration" do
    trigger_names.delete("signatures_no_delete")
    expect(described_class.triggers).to include(ok: false, missing: [ "signatures_no_delete" ])
    expect(described_class.run[:ok]).to be(false)
  end

  it "échoue si un trigger porte le bon nom mais un autre corps (ADR-0025 B1 : le trigger d'UPDATE des signatures)" do
    allow(described_class).to receive(:trigger_bodies)
      .and_return(trigger_bodies.merge("signatures_no_update" => "SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'x'"))
    report = described_class.run
    expect(report[:ok]).to be(false)
    expect(report[:triggers]).to include(ok: false, altered: [ "signatures_no_update" ])
  end

  it "échoue sur un trigger, une routine, un événement ou une vue en trop (planté par une archive)" do
    trigger_names << "pirate"
    extra_objects.push("routine f", "event e", "view v")
    expect(described_class.triggers).to include(ok: false, unexpected: [ "pirate", "routine f", "event e", "view v" ])
  end

  it "interroge information_schema sur les deux bases restaurées (principale et files)" do
    allow(described_class).to receive(:select_values).and_call_original
    schemas = [ ActiveRecord::Base.connection.current_database, SolidQueue::Record.connection.current_database ]
    allow(ActiveRecord::Base.connection).to receive(:select_values).and_return([])
    described_class.select_values(described_class::TRIGGERS_QUERY)
    expect(ActiveRecord::Base.connection).to have_received(:select_values).with(
      "SELECT trigger_name FROM information_schema.triggers WHERE trigger_schema IN (#{schemas.map { |db| "'#{db}'" }.join(',')})"
    )
  end

  it "journalise une sauvegarde dans la chaîne globale (seuil:backup:record)" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:backup:record")
    Rake::Task["seuil:backup:record"].reenable
    Rake::Task["seuil:backup:record"].invoke("backup.created", "/srv/backups/seuil-backup-20261024.tar.age", "1234", "abc")
    event = CrossTenant::AuditTrail.events_for(nil).last
    expect([ event.action, event.after_data ]).to eq([ "backup.created", { "file" => "seuil-backup-20261024.tar.age", "bytes" => 1234, "sha256" => "abc" } ])
  end
end
