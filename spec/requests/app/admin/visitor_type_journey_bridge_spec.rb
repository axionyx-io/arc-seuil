# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, ADM-14, ADM-15, V2-14 (E6, ordre d'Axionyx du 02/12 21h53) : le parcours d'un type ne
# s'écrit plus que par l'onglet Parcours du Studio (brouillon, puis publication commune). L'écran et l'API des types
# IGNORENT flow et flow_rules (compatibilité d'un ancien client) : ni le type ni le brouillon de parcours ne bougent,
# même un brouillon modifié par l'onglet. Un type créé reçoit son brouillon (parcours par défaut) ; un modèle copié ou
# appliqué (ADM-15) emporte le brouillon de parcours du modèle ; un brouillon travaillé n'est remplacé que sur
# confirmation (revue E6 M1). Un champ qui mène un aiguillage (brouillon ou version servie) ne se supprime pas (j2).
RSpec.describe "Back-office : le parcours d'un type ne s'écrit que dans l'onglet Parcours (V2-14, E6)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:visitor_type) do
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.find_by!(key: "contractor").tap { |type| create(:form_field, visitor_type: type, key: "hauteur", kind: "boolean") }
    end
  end
  let(:branched) do
    Journey::Legacy.document_for(%w[identity host form policy tasks photo summary], [ { "skip" => "photo", "field" => "hauteur", "equals" => false } ])
  end

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def draft_of(type) = with_tenant(acme) { JourneyVersion.drafts.find_by(visitor_type_id: type.id) }
  def put_draft(type, document)
    put("/app/admin/journeys/#{type.public_id}/draft", params: { document: document, base_sha256: draft_of(type)&.sha256 }.to_json,
                                                       headers: { "CONTENT_TYPE" => "application/json" })
  end

  it "ignore flow et flow_rules à la modification d'un type : ni le type ni le brouillon (modifié par l'onglet) ne changent" do
    put_draft(visitor_type, branched)
    expect(response).to have_http_status(:ok)
    before_type = with_tenant(acme) { visitor_type.reload.slice(:flow, :flow_rules) }
    before_draft = draft_of(visitor_type).slice(:document, :sha256)

    patch "/app/admin/visitor_types/#{visitor_type.public_id}",
          params: { visitor_type: { flow: %w[identity host summary], flow_rules: [ { skip: "photo", field: "hauteur", equals: true } ], position: 7 } }, as: :json
    expect(response).to have_http_status(:ok), response.body
    expect(with_tenant(acme) { visitor_type.reload.slice(:flow, :flow_rules) }).to eq(before_type)
    expect(with_tenant(acme) { visitor_type.reload.position }).to eq(7) # le reste de la modification passe
    expect(draft_of(visitor_type).slice(:document, :sha256)).to eq(before_draft)
    expect(draft_of(visitor_type).document).to eq(branched)
  end

  it "un type créé reçoit son brouillon de parcours (parcours par défaut : flow envoyé ignoré)" do
    post "/app/admin/visitor_types", params: { visitor_type: { key: "auditeur", name_i18n: { fr: "Auditeur" }, flow: %w[identity host summary] } }
    expect(response).to have_http_status(:created)
    created = with_tenant(acme) { VisitorType.find_by!(key: "auditeur") }
    expect(created.flow).to eq(VisitorType::DEFAULT_FLOW)
    expect(draft_of(created).document).to eq(with_tenant(acme) { Journey::Legacy.from(created) })
  end

  it "un modèle copié ou appliqué (ADM-15) emporte le brouillon de parcours du modèle" do
    put_draft(visitor_type, branched)
    post "/app/admin/visitor_types/#{visitor_type.public_id}/duplicate", params: { key: "intervenant_bis", name_i18n: { fr: "Intervenant bis" } }
    expect(response).to have_http_status(:created)
    copy = with_tenant(acme) { VisitorType.find_by!(key: "intervenant_bis") }
    expect(draft_of(copy).document).to eq(branched)

    target = with_tenant(acme) { VisitorType.find_by!(key: "visitor") }
    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: visitor_type.public_id, apply: true }
    expect(response).to have_http_status(:ok), response.body
    expect(draft_of(target).document).to eq(branched)
  end

  describe "modèle appliqué sur un brouillon travaillé (revue E6 M1)" do
    let(:target) { with_tenant(acme) { VisitorType.find_by!(key: "visitor") } }
    let(:worked) { Journey::Legacy.document_for(%w[identity host policy summary], []) }

    before do
      put_draft(visitor_type, branched)
      put_draft(target, worked)
    end

    it "l'aperçu annonce le remplacement (changes.journey) ; appliquer sans confirm_journey_replace : 409, rien n'est remplacé", :aggregate_failures do
      post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: visitor_type.public_id }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("changes", "journey")).to eq("replaces_draft" => true, "before" => %w[identity host policy summary],
                                                                   "after" => %w[identity host form policy tasks photo summary])
      settings_before = with_tenant(acme) { target.reload.attributes.except("updated_at") }
      audit_before = with_tenant(acme) { AuditEvent.count }

      post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: visitor_type.public_id, apply: true }
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq("error" => "journey_replace_unconfirmed",
                                         "journey" => { "before" => %w[identity host policy summary], "after" => %w[identity host form policy tasks photo summary] })
      expect(draft_of(target).document).to eq(worked)
      expect(with_tenant(acme) { target.reload.attributes.except("updated_at") }).to eq(settings_before)
      expect(with_tenant(acme) { AuditEvent.count }).to eq(audit_before)

      post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: visitor_type.public_id, apply: true, confirm_journey_replace: true }
      expect(response).to have_http_status(:ok), response.body
      expect(draft_of(target).document).to eq(branched)
    end
  end

  describe "suppression d'un champ qui mène un aiguillage (revue E6 j2)" do
    let(:site) { create(:site, tenants: [ acme ]) }
    let(:plain) { Journey::Legacy.document_for(%w[identity host form policy tasks photo summary], []) }

    def delete_field = delete("/app/admin/visitor_types/#{visitor_type.public_id}/form_fields/hauteur")
    def field_kept? = with_tenant(acme) { visitor_type.form_fields.exists?(key: "hauteur") }

    it "refusée tant que le brouillon l'utilise : 422 qui nomme le type et l'étape" do
      put_draft(visitor_type, branched)
      delete_field
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to eq("used_by_journey")
      expect(response.parsed_body["uses"]).to eq([ { "source" => "draft", "step" => "photo" } ])
      expect(response.parsed_body["details"].sole).to include(visitor_type.name, "Photo", "brouillon")
      expect(field_kept?).to be(true)
    end

    it "refusée tant que la version servie l'utilise, même retirée du brouillon ; acceptée ensuite" do
      put_draft(visitor_type, branched)
      KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
      put_draft(visitor_type, plain)
      delete_field
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["uses"]).to eq([ { "source" => "published", "step" => "photo" } ])
      expect(response.parsed_body["details"].sole).to include(visitor_type.name, "Photo", "version publiée")
      expect(field_kept?).to be(true)

      KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
      delete_field
      expect(response).to have_http_status(:no_content)
      expect(field_kept?).to be(false)
    end
  end
end
