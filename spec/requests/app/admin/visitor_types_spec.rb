# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : types de visiteurs et champs (ADM-04, ADM-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:globex_type) { with_tenant(globex) { create(:visitor_type, key: "secret_globex") } }

  before { map_groups!(acme) }

  def audit_actions = with_tenant(acme) { AuditEvent.pluck(:action) }

  # V2-14 : plus de flow / flow_rules dans le JSON ; résumé du parcours PUBLIÉ
  # (journey_summary : étapes dans l'ordre servi ; branches : nombre d'aiguillages).
  it "liste les cinq types installés avec le résumé de leur parcours, sans ceux de Globex" do
    visitor_type
    globex_type
    sign_in("b.keller")
    get "/app/admin/visitor_types"
    body = response.parsed_body
    expect(body["visitor_types"].map { |t| t["key"] }).to eq(%w[visitor contractor group delivery candidate])
    group = body["visitor_types"].find { |t| t["key"] == "group" }
    expect(group).to include("journey_summary" => %w[identity host form summary], "branches" => 0, "send_wifi" => false, "group_visit" => true)
    expect(group.keys).not_to include("flow", "flow_rules")
    expect(body["screens"]).to include("photo")
    expect(response.body).not_to include("secret_globex")
  end

  # V2-14 (E6) : le parcours ne s'écrit plus ici mais dans l'onglet Parcours du Studio (spec/requests/app/admin/
  # journeys_spec.rb, qui refuse aussi un parcours impossible) ; flow envoyé par un ancien client est ignoré.
  it "crée un type avec ses champs standard et le parcours par défaut ; flow envoyé est ignoré, le reste est modifié" do
    sign_in("b.keller")
    post "/app/admin/visitor_types", params: { visitor_type: { key: "auditeur", name_i18n: { fr: "Auditeur", de: "Prüfer" },
                                                               flow: %w[identity host policy summary], send_wifi: false } }
    expect(response).to have_http_status(:created)
    created = response.parsed_body["visitor_type"]
    expect(created["form_fields"].map { |f| f["key"] }).to eq(FormField::STANDARD_KEYS)
    expect(created).to include("journey_summary" => VisitorType::DEFAULT_FLOW, "send_wifi" => false)

    patch "/app/admin/visitor_types/#{created['public_id']}", params: { visitor_type: { flow: %w[host identity summary], send_wifi: true } }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["visitor_type"]).to include("journey_summary" => VisitorType::DEFAULT_FLOW, "send_wifi" => true)
    expect(audit_actions).to include("visitor_type.created", "visitor_type.updated")
  end

  it "règle l'exigence des champs standard (sauf le nom), ajoute une liste personnalisée et refuse de supprimer un champ standard" do
    sign_in("b.keller")
    base = "/app/admin/visitor_types/#{visitor_type.public_id}/form_fields"
    patch "#{base}/phone", params: { form_field: { requirement: "required" } }
    expect(response.parsed_body.dig("form_field", "requirement")).to eq("required")
    patch "#{base}/last_name", params: { form_field: { requirement: "hidden" } }
    expect(response).to have_http_status(:unprocessable_content)

    post base, params: { form_field: { key: "vehicle", kind: "list", requirement: "optional", label_i18n: { fr: "Véhicule" },
                                       options: [ { value: "car", label_i18n: { fr: "Voiture" } }, { value: "bike", label_i18n: { fr: "Vélo" } } ] } }
    expect(response).to have_http_status(:created)
    expect(response.parsed_body.dig("form_field", "options").map { |o| o["value"] }).to eq(%w[car bike])

    delete "#{base}/first_name"
    expect(response).to have_http_status(:unprocessable_content)
    delete "#{base}/vehicle"
    expect(response).to have_http_status(:no_content)
    expect(audit_actions).to include("form_field.created", "form_field.updated", "form_field.deleted")
  end

  it "refuse une liste sans option et un type de champ inconnu" do
    sign_in("b.keller")
    base = "/app/admin/visitor_types/#{visitor_type.public_id}/form_fields"
    post base, params: { form_field: { key: "badge", kind: "list", label_i18n: { fr: "Badge" } } }
    expect(response).to have_http_status(:unprocessable_content)
    post base, params: { form_field: { key: "fichier", kind: "file", label_i18n: { fr: "Fichier" } } }
    expect(response).to have_http_status(:unprocessable_content)
  end

  # V2-14 : supprimer RETIRE le type ; il quitte l'administration aussitôt, la tablette
  # jusqu'à « Publier » ; la ligne n'est effacée que si rien ne la cite (ici : une visite la garde).
  it "retire un type utilisé par une visite sans effacer la visite, efface un type inutilisé" do
    sign_in("b.keller")
    visit = with_tenant(acme) { create(:visit, visitor_type: visitor_type, site: create(:site, tenants: [ acme ])) }
    delete "/app/admin/visitor_types/#{visitor_type.public_id}"
    expect(response).to have_http_status(:no_content), response.body
    expect(with_tenant(acme) { [ visitor_type.reload.retired_at.present?, visit.reload.visitor_type_id ] }).to eq([ true, visitor_type.id ])
    get "/app/admin/visitor_types"
    expect(response.parsed_body["visitor_types"].pluck("public_id")).not_to include(visitor_type.public_id)
    get "/app/admin/visitor_types/#{visitor_type.public_id}"
    expect(response).to have_http_status(:not_found)
    expect(audit_actions).to include("visitor_type.deleted")

    unused = with_tenant(acme) { create(:visitor_type) }
    delete "/app/admin/visitor_types/#{unused.public_id}"
    expect(response).to have_http_status(:no_content), response.body
    expect(with_tenant(acme) { VisitorType.exists?(unused.id) }).to be(false)
  end

  it "ne touche jamais un type de Globex (404) et réserve le paramétrage à l'administrateur" do
    sign_in("b.keller")
    patch "/app/admin/visitor_types/#{globex_type.public_id}", params: { visitor_type: { position: 9 } }
    expect(response).to have_http_status(:not_found)
    post "/app/admin/visitor_types/#{globex_type.public_id}/form_fields", params: { form_field: { key: "x", kind: "text", label_i18n: { fr: "X" } } }
    expect(response).to have_http_status(:not_found)
    delete "/app/session"
    sign_in("d.favre")
    get "/app/admin/visitor_types"
    expect(response).to have_http_status(:forbidden)
    post "/app/admin/visitor_types", params: { visitor_type: { key: "hote", name_i18n: { fr: "Hôte" } } }
    expect(response).to have_http_status(:forbidden)
  end
end
