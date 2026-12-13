# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-15 (modèles de parcours réutilisables : la duplication reprend tout le réglage du type,
# y compris le questionnaire de pré-visite et les documents demandés de VIS-13) ; VIS-13 (questionnaire conservé par
# la copie du type).
RSpec.describe VisitorTypeTemplate do
  let(:acme) { create(:tenant, :acme) }

  # Garde : une colonne ajoutée à visitor_types ou form_fields doit être décidée ici (copiée ou exclue nommément),
  # sinon le prochain réglage du type se perd en silence à la duplication (trou VIS-13 trouvé sur la vague 1).
  it "décide chaque colonne de visitor_types : copiée ou exclue nommément, jamais les deux" do
    columns = VisitorType.column_names
    expect(described_class::COPIED & described_class::EXCLUDED.keys).to be_empty
    expect(columns - described_class::COPIED - described_class::EXCLUDED.keys).to be_empty,
      "colonne(s) de visitor_types ni copiée(s) ni exclue(s) dans VisitorTypeTemplate : " \
      "#{(columns - described_class::COPIED - described_class::EXCLUDED.keys).join(', ')}"
    expect(described_class::COPIED + described_class::EXCLUDED.keys - columns).to be_empty
  end

  it "décide chaque colonne de form_fields : copiée ou exclue nommément" do
    columns = FormField.column_names
    expect(described_class::FIELD_COPIED & described_class::FIELD_EXCLUDED.keys).to be_empty
    expect(columns - described_class::FIELD_COPIED - described_class::FIELD_EXCLUDED.keys).to be_empty
    expect(described_class::FIELD_COPIED + described_class::FIELD_EXCLUDED.keys - columns).to be_empty
  end

  it "décide chaque pièce jointe du type" do
    expect(VisitorType.reflect_on_all_attachments.map { |a| a.name.to_s }).to match_array(described_class::ATTACHMENTS)
  end

  it "reprend questionnaire, documents demandés, champs, règles et consignes sous la nouvelle clé" do
    with_tenant(acme) do
      source = create(:visitor_type, :contractor, flow: %w[identity host form policy tasks safety summary],
                                                  questionnaire: true, safety_frequency: "first",
                                                  safety_text_i18n: { "fr" => "Casque au chantier" },
                                                  document_requests: [ { "key" => "assurance", "required" => true,
                                                                         "label_i18n" => { "fr" => "Attestation d'assurance" } } ])
      create(:form_field, visitor_type: source, key: "habilitation", kind: "boolean", requirement: "required")
      source.reload.update!(flow_rules: [ { "skip" => "safety", "field" => "habilitation", "equals" => true } ])

      copy = described_class.duplicate!(source, key: "electricien", name_i18n: { "fr" => "Électricien" })

      expect(copy.questionnaire).to be(true)
      expect(copy.pre_visit?).to be(true)
      expect(copy.document_requests).to eq(source.document_requests)
      expect(copy.attributes.slice(*described_class::COPIED)).to eq(source.reload.attributes.slice(*described_class::COPIED))
      expect(copy.form_fields.map { |f| f.attributes.slice(*described_class::FIELD_COPIED) })
        .to eq(source.form_fields.map { |f| f.attributes.slice(*described_class::FIELD_COPIED) })
      expect(copy.public_id).not_to eq(source.public_id)
    end
  end

  it "nomme à l'écran, en FR, DE et EN, chaque réglage que l'application d'un modèle peut changer" do
    %w[fr de en].each do |locale|
      labels = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "admin", "template_setting")
      # flow / flow_rules ne sont plus copiés (V2-14 : brouillon de parcours) ; leurs libellés, chez E6-UI, partent ensuite.
      expect(labels.keys - %w[flow flow_rules]).to match_array(described_class::COPIED + described_class::ATTACHMENTS)
    end
  end

  describe "modèle appliqué à un type existant (plan l.101)" do
    def template!
      create(:visitor_type, key: "intervenant", flow: %w[identity host form tasks safety summary], questionnaire: true,
                            safety_text_i18n: { "fr" => "Casque." },
                            task_templates: [ { "label_i18n" => { "fr" => "Casque" }, "kind" => "ppe", "required" => true } ],
                            document_requests: [ { "key" => "assurance", "required" => true, "label_i18n" => { "fr" => "Assurance" } } ]).tap do |type|
        create(:form_field, visitor_type: type, key: "habilitation", kind: "boolean", requirement: "required", label_i18n: { "fr" => "Habilité" })
        create(:form_field, visitor_type: type, key: "vehicule", kind: "text", label_i18n: { "fr" => "Plaque" })
        type.reload.update!(flow_rules: [ { "skip" => "safety", "field" => "habilitation", "equals" => true } ])
      end
    end

    it "montre les différences sans rien écrire, puis aligne le type et garde ses propres champs, journalisé", :aggregate_failures do
      with_tenant(acme) do
        source = template!
        target = create(:visitor_type, key: "electricien")
        create(:form_field, visitor_type: target, key: "vehicule", kind: "text", label_i18n: { "fr" => "Véhicule" })
        create(:form_field, visitor_type: target, key: "badge_chantier", kind: "text", label_i18n: { "fr" => "Badge" })

        preview = described_class.changes(source, target.reload)
        expect(preview["settings"]).to include("questionnaire", "document_requests", "task_templates", "safety_text_i18n")
        expect(preview["settings"]).not_to include("flow", "flow_rules") # parcours : changes.journey (V2-14)
        expect(preview["fields"]).to eq("added" => [ "habilitation" ], "updated" => [ "vehicule" ])
        expect(preview["kept_fields"]).to eq([ "badge_chantier" ])
        expect(target.reload.questionnaire).to be(false) # l'aperçu n'écrit rien

        described_class.apply!(source, target)
        target.reload
        expect(target.attributes.slice(*described_class::COPIED)).to eq(source.reload.attributes.slice(*described_class::COPIED))
        expect(target.form_fields.map(&:key)).to contain_exactly("vehicule", "badge_chantier", "habilitation")
        expect(target.form_fields.find_by!(key: "vehicule").label_i18n).to eq("fr" => "Plaque")
        expect([ target.key, target.name_i18n["fr"] ]).to eq([ "electricien", "Visiteur" ]) # clé et nom propres au type
        event = AuditEvent.where(action: "visitor_type.updated").last
        expect(event.after_data).to include("template" => source.public_id, "form_fields" => 2)
        steps = JourneyVersion.steps_of(JourneyVersion.current_document(source))
        expect(described_class.changes(source, target)["journey"]).to eq("replaces_draft" => false, "before" => steps, "after" => steps) # V2-14 E6 M1
        expect(described_class.changes(source, target).except("journey")).to eq("settings" => [], "fields" => { "added" => [], "updated" => [] },
                                                             "kept_fields" => [ "badge_chantier" ], "kind_conflicts" => [],
                                                             "safety_video" => false)
      end
    end

    it "nomme un champ de même clé mais d'un autre type et refuse l'application, sans rien écrire", :aggregate_failures do
      with_tenant(acme) do
        source = template!
        target = create(:visitor_type, key: "electricien")
        create(:form_field, visitor_type: target, key: "vehicule", kind: "list", options: [ { "value" => "camion", "label_i18n" => { "fr" => "Camion" } } ],
                            label_i18n: { "fr" => "Véhicule" })
        expect(described_class.changes(source, target.reload)["kind_conflicts"]).to eq([ "vehicule" ])
        expect { described_class.apply!(source, target) }.to raise_error(described_class::KindConflict, "vehicule")
        expect([ target.reload.questionnaire, target.form_fields.find_by!(key: "vehicule").kind ]).to eq([ false, "list" ])
        expect(target.form_fields.pluck(:key)).not_to include("habilitation")
      end
    end

    # Revue ceccddb (LOW) : jamais de purge dans la transaction ; une application annulée garde la vidéo d'origine.
    def video(bytes)
      { io: StringIO.new("\x00\x00\x00\x18ftypisom".b + bytes.b), filename: "consignes.mp4", content_type: "video/mp4" }
    end

    it "garde la vidéo d'origine quand l'application échoue, qu'elle soit remplacée ou retirée", :aggregate_failures do
      with_tenant(acme) do
        target = create(:visitor_type, key: "electricien").tap { |type| type.safety_video.attach(**video("origine")) }
        allow(Seuil::Audit).to receive(:record).and_raise("journal en panne") # échec après l'écriture
        [ template!.tap { |type| type.safety_video.attach(**video("modele")) }, create(:visitor_type, key: "sans_video") ].each do |source|
          expect { described_class.apply!(source, target.reload) }.to raise_error("journal en panne")
          expect(target.reload.safety_video.download).to end_with("origine")
        end
      end
    end

    it "ne purge jamais l'ancienne vidéo : seul le balayage de nuit la supprimera (V2 point 18)", :aggregate_failures do
      with_tenant(acme) do
        target = create(:visitor_type, key: "electricien").tap { |type| type.safety_video.attach(**video("origine")) }
        old = target.safety_video.blob
        described_class.apply!(create(:visitor_type, key: "sans_video"), target.reload)
        expect(target.reload.safety_video).not_to be_attached
        expect(ActiveStorage::Blob.exists?(old.id)).to be(true) # pas purgée sur place
        expect(SolidQueue::Job.where(class_name: "ActiveStorage::PurgeJob").count).to eq(0) # rien en file : SafetyVideoSweepJob
      end
    end

    it "refuse le même type" do
      with_tenant(acme) do
        type = template!
        expect { described_class.changes(type, type) }.to raise_error(described_class::Invalid)
      end
    end
  end
end
