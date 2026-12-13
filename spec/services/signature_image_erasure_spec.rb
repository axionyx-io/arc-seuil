# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-01, RGPD-02, RGPD-04, ADM-12, KIO-05. ADR-0025 partie B1 :
# l'IMAGE de la signature manuscrite est effacée avec les autres données du visiteur, à la purge de conservation et à
# l'effacement d'une personne ; la pièce jointe est supprimée et le blob PURGÉ (ligne et fichier du stockage), pas
# seulement détaché. La preuve reste : date, version, empreinte du texte signé, sans empreinte de l'image. Contre-
# épreuves : une signature récente garde son image ; une annulation laisse tout intact ; le trigger refuse toute autre
# modification.
RSpec.describe "Image de la signature effacée, preuve gardée (ADR-0025 B1)", :roles, type: :model do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:png) { fake_png }
  let(:erased) { { attachment: false, blob: false, file: false, image_sha256: nil } }

  def signed_visit(at:, last_name: "Curie", visitor: nil)
    with_tenant(acme) do
      visitor ||= create(:visitor, first_name: "Marie", last_name: last_name, email: "#{last_name.downcase}@radium.example")
      visit = create(:visit, site: site, scheduled_at: at, status: "left")
      create(:visit_visitor, visit: visit, visitor: visitor)
      check_in = create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: at, left_at: at + 1.hour, answers: { "vehicule" => "VD 1" })
      [ visitor, signature_with_image(visitor, check_in: check_in, at: at) ]
    end
  end

  # Comme PolicySigning : image jointe avant l'enregistrement (la ligne est ensuite en lecture seule).
  def signature_with_image(visitor, check_in: nil, at: Time.current, via: "kiosk")
    signature = build(:signature, visitor: visitor, check_in: check_in, policy: create(:policy), signed_at: at, expires_at: at + 365.days,
                                  via: via, image_sha256: Digest::SHA256.hexdigest(png))
    signature.image.attach(io: StringIO.new(png), filename: "signature.png", content_type: "image/png")
    signature.save!
    signature
  end

  # État de l'image (pièce jointe, blob, fichier du stockage) et de la preuve d'une signature.
  def image_state(signature)
    blob = signature.image.blob
    lambda do
      with_tenant(acme) do
        { attachment: ActiveStorage::Attachment.exists?(record_type: "Signature", record_id: signature.id),
          blob: ActiveStorage::Blob.exists?(blob.id), file: ActiveStorage::Blob.service.exist?(blob.key),
          image_sha256: Signature.find(signature.id).image_sha256 }
      end
    end
  end

  def proof(signature)
    with_tenant(acme) { Signature.find(signature.id).slice(:signed_at, :policy_id, :policy_version, :policy_sha256, :locale, :via) }
  end

  it "efface à la purge l'image d'un passage échu, garde la preuve, et garde l'image d'une signature récente" do
    visitor, old_signature = signed_visit(at: 500.days.ago)
    _, recent_signature = signed_visit(at: 2.days.ago, visitor: visitor) # même visiteur, passage récent
    old_state = image_state(old_signature)
    recent_state = image_state(recent_signature)
    old_proof = proof(old_signature)
    expect(old_state.call).to eq(attachment: true, blob: true, file: true, image_sha256: Digest::SHA256.hexdigest(png))

    counts = with_tenant(acme) { RetentionPurge.new.run!.counts }
    expect(old_state.call).to eq(erased)
    expect(proof(old_signature)).to eq(old_proof) # date, version, empreinte du texte signé : inchangées
    expect(recent_state.call).to include(attachment: true, blob: true, file: true) # contre-épreuve : rien de récent
    expect(counts).to include("signature_images_erased" => 1)
    event = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "purge.executed" }
    expect(event.after_data).to include("signature_images_erased" => 1)
  end

  it "efface à la purge l'image d'une signature par lien d'un visiteur sans visite récente, anonymisé" do
    signature, visitor = with_tenant(acme) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner")
      signature = signature_with_image(visitor, via: "link")
      visitor.update_columns(updated_at: 500.days.ago) # rubocop:disable Rails/SkipsModelValidations
      [ signature, visitor ]
    end
    state = image_state(signature)
    with_tenant(acme) { RetentionPurge.new.run! }
    expect(state.call).to eq(erased)
    expect(with_tenant(acme) { Visitor.find(visitor.id).slice(:first_name, :last_name) }).to eq("first_name" => nil, "last_name" => "—")
    expect(with_tenant(acme) { Signature.exists?(signature.id) }).to be(true)
  end

  it "efface à l'effacement RGPD-04 l'image de toutes les signatures de la personne, et celle-là seulement" do
    visitor, signature = signed_visit(at: 2.days.ago)
    other, other_signature = signed_visit(at: 2.days.ago, last_name: "Meitner")
    state = image_state(signature)
    other_state = image_state(other_signature)
    kept = proof(signature)

    counts = with_tenant(acme) { DataSubject.new(visitor).erase! }
    expect(state.call).to eq(erased)
    expect(proof(signature)).to eq(kept)
    expect(counts).to include("signature_images_erased" => 1)
    expect(other_state.call).to include(attachment: true, blob: true, file: true) # l'autre visiteur garde la sienne
    expect(with_tenant(acme) { Visitor.find(other.id).last_name }).to eq("Meitner")
  end

  it "laisse l'image intacte si la transaction de l'effacement est annulée (fichier purgé après validation seulement)" do
    visitor, signature = signed_visit(at: 2.days.ago)
    state = image_state(signature)
    with_tenant(acme) do
      ActiveRecord::Base.transaction(requires_new: true) do
        DataSubject.new(visitor).erase!
        raise ActiveRecord::Rollback
      end
    end
    expect(state.call).to eq(attachment: true, blob: true, file: true, image_sha256: Digest::SHA256.hexdigest(png))
  end

  describe "trigger d'ajout seul (signatures_no_update)" do
    let(:signature) { signed_visit(at: 2.days.ago).last }

    def update!(**changes)
      with_tenant(acme) { Signature.where(id: signature.id).update_all(**changes) } # rubocop:disable Rails/SkipsModelValidations
    end

    it "n'autorise que le passage de l'empreinte de l'image à NULL, toutes les autres colonnes inchangées" do
      expect { update!(policy_version: 99) }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
      expect { update!(image_sha256: "0" * 64) }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
      expect { update!(image_sha256: nil, signed_at: 1.day.ago) }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
      expect { update!(image_sha256: nil, updated_at: Time.current) }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
      expect { with_tenant(acme) { Signature.where(id: signature.id).delete_all } }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
      expect(update!(image_sha256: nil)).to eq(1)
      expect { update!(image_sha256: nil) }.to raise_error(ActiveRecord::StatementInvalid, /append-only/) # déjà NULL
    end

    it "compare chaque colonne de la table : une colonne ajoutée sans mise à jour du trigger fait échouer la CI" do
      # Texte de db/structure.sql (la base de test en est chargée ; le compte applicatif ne voit pas les triggers) ; le
      # comportement du trigger réel est prouvé par l'exemple précédent.
      body = Seuil::StructureTriggers.definitions.find { |d| d.name == "signatures_no_update" }.body
      guarded = body.scan(/NEW\.(\w+) <=> OLD\.\1/).flatten
      expect(guarded).to match_array(Signature.column_names - [ "image_sha256" ])
    end
  end

  it "relit tous les triggers de db/structure.sql pour la restauration, corps composé compris (seuil:restore:triggers)" do
    definitions = Seuil::StructureTriggers.definitions
    expect(definitions.map(&:name)).to match_array(Seuil::StructureTriggers.names)
    expect(definitions.map(&:name)).to contain_exactly("audit_events_no_update", "audit_events_no_delete",
                                                       "signatures_no_update", "signatures_no_delete",
                                                       "kiosk_releases_immutable", "kiosk_releases_no_delete", # V2-18, instantané figé
                                                       "journey_versions_no_update", "journey_versions_no_delete")
    update = definitions.find { |d| d.name == "signatures_no_update" }
    expect(update.create_sql).to start_with("CREATE TRIGGER `signatures_no_update` BEFORE UPDATE ON `signatures` FOR EACH ROW BEGIN")
    expect(update.body).to end_with("END")
    # Contre-épreuve : l'ancien motif (corps « SIGNAL … » seulement) ne reconnaissait pas ce trigger.
    old = Rails.root.join("db/structure.sql").read.scan(
      /TRIGGER `(\w+)` (BEFORE (?:UPDATE|DELETE|INSERT)) ON `(\w+)` FOR EACH ROW (SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[^']*')/
    ).map(&:first)
    # (journey_versions, V2-14 : corps composés eux aussi, BEGIN … END.)
    expect(Seuil::StructureTriggers.names - old).to contain_exactly("signatures_no_update", "kiosk_releases_immutable",
                                                                    "journey_versions_no_update", "journey_versions_no_delete")
    # Un dump avec clause DEFINER (base créée par un autre compte) est relu de même.
    with_definer = Rails.root.join("db/structure.sql").read.gsub("/*!50003 CREATE*/ /*!50003 TRIGGER", "/*!50003 CREATE*/ /*!50017 DEFINER=`seuil_admin`@`%`*/ /*!50003 TRIGGER")
    expect(Seuil::StructureTriggers.definitions(with_definer).map(&:body)).to eq(definitions.map(&:body))
  end
end
