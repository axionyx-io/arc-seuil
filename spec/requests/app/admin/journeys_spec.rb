# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, ADM-14, V2-14 (E6, ADR-0032), V2-18 (contrat §8 : l'onglet enregistre son brouillon,
# jamais de « Publier » à lui), CDC P5 (un parcours impossible n'est jamais enregistré), SECU-04 (type d'une autre entité :
# 404 neutre), ADM-09 (settings.manage).
RSpec.describe "Back-office : onglet Parcours du Studio (V2-14, E6)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:visitor_type) do
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.find_by!(key: "contractor").tap do |type|
        create(:form_field, visitor_type: type, key: "hauteur", kind: "boolean", label_i18n: { "fr" => "Travaux en hauteur ?" })
      end
    end
  end
  let(:globex_type) { with_tenant(globex) { create(:visitor_type, key: "secret_globex") } }
  let(:branched) do
    Journey::Legacy.document_for(%w[identity host form policy photo summary], [ { "skip" => "photo", "field" => "hauteur", "equals" => false } ])
  end
  let(:impossible) { Journey::Legacy.document_for(%w[host identity summary], []) }

  before do
    map_groups!(acme)
    visitor_type
  end

  def type_entry = response.parsed_body["visitor_types"].find { |type| type["public_id"] == visitor_type.public_id }
  def audit_actions = with_tenant(acme) { AuditEvent.pluck(:action) }
  def draft_document = with_tenant(acme) { JourneyVersion.drafts.find_by(visitor_type_id: visitor_type.id)&.document }
  def base = with_tenant(acme) { JourneyVersion.drafts.find_by(visitor_type_id: visitor_type.id)&.sha256 }

  def put_json(path, body) = put(path, params: body.to_json, headers: { "CONTENT_TYPE" => "application/json" })
  def post_json(path, body) = post(path, params: body.to_json, headers: { "CONTENT_TYPE" => "application/json" })

  it "liste les types de l'entité avec leur brouillon, leurs champs d'aiguillage et le catalogue des étapes, sans Globex" do
    globex_type
    sign_in("b.keller")
    get "/app/admin/journeys"
    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body["steps"]).to eq(Journey::Steps::CATALOG.keys)
    expect(body["facts"]).to include("announced", "returning", "policy_due")
    expect(type_entry["fields"]).to eq([ { "key" => "hauteur", "kind" => "boolean", "label_i18n" => { "fr" => "Travaux en hauteur ?" }, "options" => [] } ])
    # Brouillon tenu par la passerelle de l'écran du type (E-M1 a) : le parcours actuel du type.
    expect(type_entry.dig("draft", "document")).to eq(with_tenant(acme) { Journey::Legacy.from(visitor_type) })
    expect(type_entry).to include("latest_version" => nil, "published_version" => nil)
    expect(response.body).not_to include("secret_globex")
  end

  # Geste du 07/12 : la tablette saute « Formulaire » sans champ personnalisé affiché ; le Studio
  # reçoit la même règle (un champ masqué ne compte pas).
  it "dit pour chaque type s'il a un champ personnalisé affiché (sinon la tablette saute « Formulaire »)" do
    with_tenant(acme) { create(:form_field, visitor_type: VisitorType.find_by!(key: "visitor"), key: "cachee", kind: "text", requirement: "hidden") }
    sign_in("b.keller")
    get "/app/admin/journeys"
    by_key = response.parsed_body["visitor_types"].to_h { |type| [ type["key"], type["has_form_fields"] ] }
    expect(by_key).to include("contractor" => true, "visitor" => false)
  end

  it "enregistre un brouillon jouable (journal journey.draft_saved) sans rien publier" do
    sign_in("b.keller")
    put_json "/app/admin/journeys/#{visitor_type.public_id}/draft", { document: branched, base_sha256: base }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("draft", "document")).to eq(branched)
    expect(draft_document).to eq(branched)
    expect(audit_actions).to include("journey.draft_saved")
    expect(KioskRelease.unscoped.count).to eq(0)
  end

  it "refuse d'enregistrer un parcours impossible : 422 avec les erreurs du validateur, rien n'est écrit (CDC P5)" do
    sign_in("b.keller")
    put_json "/app/admin/journeys/#{visitor_type.public_id}/draft", { document: branched, base_sha256: base }
    put_json "/app/admin/journeys/#{visitor_type.public_id}/draft", { document: impossible }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["errors"].map { |error| error["key"] }).to include("journey.errors.identity_first")
    expect(draft_document).to eq(branched)

    put_json "/app/admin/journeys/#{visitor_type.public_id}/draft", { document: "pas un parcours" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["errors"]).to eq([ { "key" => "journey.errors.malformed", "details" => {} } ])
  end

  it "refuse un aiguillage sur une question que le type n'a pas (champs du type) ; vérifier n'enregistre rien" do
    before = draft_document
    sign_in("b.keller")
    unknown = Journey::Legacy.document_for(%w[identity host form photo summary], [ { "skip" => "photo", "field" => "inconnue", "equals" => true } ])
    post_json "/app/admin/journeys/#{visitor_type.public_id}/validate", { document: unknown }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["errors"].map { |error| error["key"] }).to include("journey.errors.unknown_field")
    post_json "/app/admin/journeys/#{visitor_type.public_id}/validate", { document: branched }
    expect(response.parsed_body["errors"]).to eq([])
    expect(draft_document).to eq(before)
  end

  it "liste les versions figées et reprend l'une d'elles dans le brouillon (journal journey.draft_restored), sans publier" do
    v1 = with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(branched).freeze! }
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(Journey::Legacy.document_for(%w[identity host summary], [])) }
    sign_in("b.keller")
    get "/app/admin/journeys/#{visitor_type.public_id}/versions"
    expect(response.parsed_body["versions"]).to eq([ { "id" => v1.public_id, "number" => 1, "sha256" => v1.sha256, "frozen_at" => v1.frozen_at.iso8601 } ])

    post_json "/app/admin/journeys/#{visitor_type.public_id}/restore", { version: v1.public_id, base_sha256: base }
    expect(response).to have_http_status(:ok)
    expect(draft_document).to eq(branched)
    expect(audit_actions).to include("journey.draft_restored")
    expect(KioskRelease.unscoped.count).to eq(0)
  end

  it "dit quelle version est servie au site demandé une fois publiée" do
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(branched) }
    KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
    sign_in("b.keller")
    get "/app/admin/journeys", params: { site: site.public_id }
    served = with_tenant(acme) { JourneyVersion.latest_frozen_for(visitor_type) }
    expect(type_entry["published_version"]).to include("id" => served.public_id, "number" => 1)
    expect(type_entry["latest_version"]).to include("id" => served.public_id)
  end

  it "un type d'une autre entité est introuvable, et le rôle sans settings.manage est refusé" do
    globex_draft = with_tenant(globex) { JourneyVersion.draft_for(globex_type).document }
    sign_in("b.keller")
    put_json "/app/admin/journeys/#{globex_type.public_id}/draft", { document: branched }
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(globex) { JourneyVersion.draft_for(globex_type).document }).to eq(globex_draft)

    sign_in("a.martin")
    get "/app/admin/journeys"
    expect(response).to have_http_status(:forbidden)
  end

  describe "version figée lue en entier (GET versions/:version)" do
    it "rend le document d'une version figée du type ; 404 pour un brouillon, un autre type ou une autre entité" do
      v1 = with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(branched).freeze! }
      other = with_tenant(acme) { VisitorType.find_by!(key: "visitor") }
      other_version = with_tenant(acme) { JourneyVersion.draft_for(other).freeze! }
      draft = with_tenant(acme) { JourneyVersion.draft_for(visitor_type) }
      globex_version = with_tenant(globex) { JourneyVersion.draft_for(globex_type).freeze! }
      sign_in("b.keller")

      get "/app/admin/journeys/#{visitor_type.public_id}/versions/#{v1.public_id}"
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("version" => { "id" => v1.public_id, "number" => 1, "sha256" => v1.sha256,
                                                        "frozen_at" => v1.frozen_at.iso8601, "document" => branched })
      [ [ visitor_type, draft ], [ visitor_type, other_version ], [ visitor_type, globex_version ], [ globex_type, globex_version ] ].each do |type, version|
        get "/app/admin/journeys/#{type.public_id}/versions/#{version.public_id}"
        expect(response).to have_http_status(:not_found)
        expect(response.body).not_to include(version.sha256)
      end
    end
  end

  describe "enregistrements concurrents (revue E6 M2 : base_sha256, 409 stale)" do
    let(:shorter) { Journey::Legacy.document_for(%w[identity host summary], []) }

    it "le second écran qui enregistre sur une base périmée reçoit 409 stale, avec l'auteur et l'heure, rien n'est écrit" do
      read_by_both = base
      sign_in("b.keller")
      put_json "/app/admin/journeys/#{visitor_type.public_id}/draft", { document: branched, base_sha256: read_by_both }
      expect(response).to have_http_status(:ok)
      saved = with_tenant(acme) { JourneyVersion.drafts.find_by!(visitor_type_id: visitor_type.id) }
      count = audit_actions.size

      put_json "/app/admin/journeys/#{visitor_type.public_id}/draft", { document: shorter, base_sha256: read_by_both }
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq("error" => "stale", "modified_by" => saved.author.name, "modified_at" => saved.updated_at.iso8601)
      expect(draft_document).to eq(branched)
      expect(audit_actions.size).to eq(count)

      put_json "/app/admin/journeys/#{visitor_type.public_id}/draft", { document: shorter }
      expect(response).to have_http_status(:conflict)
      expect(draft_document).to eq(branched)
    end

    it "une reprise de version sur une base périmée reçoit 409 stale, rien n'est écrit" do
      v1 = with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(shorter).freeze! }
      stale_base = base
      with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(branched) }
      sign_in("b.keller")
      post_json "/app/admin/journeys/#{visitor_type.public_id}/restore", { version: v1.public_id, base_sha256: stale_base }
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to include("error" => "stale", "modified_by" => nil)
      expect(draft_document).to eq(branched)
      expect(audit_actions).not_to include("journey.draft_restored")
    end
  end

  it "reprend une version seulement si elle est encore jouable avec les champs ACTUELS du type (revue E6 j1)" do
    v1 = with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(branched).freeze! }
    plain = Journey::Legacy.document_for(%w[identity host form policy summary], [])
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(plain) }
    with_tenant(acme) { visitor_type.form_fields.find_by!(key: "hauteur").update!(kind: "text") } # la question ne peut plus aiguiller
    sign_in("b.keller")
    post_json "/app/admin/journeys/#{visitor_type.public_id}/restore", { version: v1.public_id, base_sha256: base }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["errors"].map { |error| error["key"] }).to include("journey.errors.field_kind")
    expect(draft_document).to eq(plain)
    expect(audit_actions).not_to include("journey.draft_restored")
  end
end
