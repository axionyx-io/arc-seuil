# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-14 (règles conditionnelles du parcours, réglées par l'administrateur). V2-14 (E6) : les règles
# en liste ne s'écrivent plus par l'API des types (ignorées) : les aiguillages se règlent dans l'onglet Parcours du
# Studio. Les règles en liste déjà enregistrées gardent leurs protections (champ ou option cités) tant que la colonne
# existe ; elles sont posées ici au niveau du modèle.
RSpec.describe "Back-office : règles du parcours d'un type de visiteur (ADM-14)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:visitor_type) do
    with_tenant(acme) do
      VisitorType.install_defaults!.first.tap { |type| create(:form_field, visitor_type: type, key: "accompagne", kind: "boolean") }
    end
  end
  let(:path) { "/app/admin/visitor_types/#{visitor_type.public_id}" }

  before { map_groups!(acme) }

  def rules!(rules) = with_tenant(acme) { visitor_type.reload.update!(flow_rules: rules) }

  it "ignore une règle envoyée à l'API des types (V2-14, E6) ; le modèle refuse toujours une règle invalide" do
    sign_in("b.keller")
    patch path, params: { visitor_type: { flow_rules: [ { skip: "policy", field: "accompagne", equals: "true" } ] } }, as: :json
    expect(response).to have_http_status(:ok), response.body
    expect(response.parsed_body["visitor_type"]).not_to have_key("flow_rules") # plus rendues (décision 03/12 00h38)
    expect(with_tenant(acme) { visitor_type.reload.flow_rules }).to eq([])
    expect(with_tenant(acme) { AuditEvent.where(action: "visitor_type.updated").count }).to eq(0)

    with_tenant(acme) do
      expect(visitor_type.reload.update(flow_rules: [ { "skip" => "summary", "field" => "accompagne", "equals" => true } ])).to be(false)
      expect(visitor_type.reload.update(flow_rules: [ { "skip" => "policy", "field" => "last_name", "equals" => "Curie" } ])).to be(false)
    end
  end

  it "refuse de supprimer un champ qui porte une règle, puis le supprime une fois la règle retirée" do
    sign_in("b.keller")
    rules!([ { "skip" => "policy", "field" => "accompagne", "equals" => true } ])
    delete "#{path}/form_fields/accompagne"
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("règle du parcours")
    rules!([])
    delete "#{path}/form_fields/accompagne"
    expect(response).to have_http_status(:no_content)
  end

  it "réserve les règles à l'administrateur de l'entité" do
    globex_type = with_tenant(globex) { create(:visitor_type) }
    sign_in("b.keller")
    patch "/app/admin/visitor_types/#{globex_type.public_id}", params: { visitor_type: { flow_rules: [] } }, as: :json
    expect(response).to have_http_status(:not_found)
    delete "/app/session"
    sign_in("d.favre") # hôte : le type n'est pas dans sa portée (404), rien n'est écrit
    patch path, params: { visitor_type: { flow_rules: [ { skip: "policy", field: "accompagne", equals: true } ] } }, as: :json
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { visitor_type.reload.flow_rules }).to eq([])
  end

  # Revue de code d'ADM-14 : retirer l'option citée par une règle, ou masquer son champ, rendrait la règle morte ;
  # refusé comme la suppression (même message), rien n'est écrit ; une modification sans effet sur la règle passe.
  it "refuse de retirer l'option citée par une règle ou de masquer son champ, sans rien écrire", :aggregate_failures do
    option = ->(value) { { value: value, label_i18n: { fr: value.capitalize } } }
    with_tenant(acme) { create(:form_field, visitor_type: visitor_type, key: "venue", kind: "list", options: [ { "value" => "livraison", "label_i18n" => { "fr" => "Livraison" } }, { "value" => "reunion", "label_i18n" => { "fr" => "Réunion" } } ]) }
    sign_in("b.keller")
    rules!([ { "skip" => "policy", "field" => "venue", "equals" => "livraison" } ])
    patch "#{path}/form_fields/venue", params: { form_field: { options: [ option.("reunion") ] } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("règle du parcours")
    patch "#{path}/form_fields/venue", params: { form_field: { requirement: "hidden" } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    field = with_tenant(acme) { visitor_type.form_fields.find_by!(key: "venue") }
    expect([ field.option_values, field.requirement ]).to eq([ %w[livraison reunion], "optional" ])
    patch "#{path}/form_fields/venue", params: { form_field: { options: [ option.("livraison"), option.("visite") ] } }, as: :json
    expect(response).to have_http_status(:ok) # l'option citée reste : modification permise
  end
end
