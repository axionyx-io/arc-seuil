# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-01, ADM-04. Installation à blanc, constat c : le formulaire de visite
# reçoit la liste des types de l'entité (vide sur une installation neuve, un type d'une autre entité ne compte pas) et
# visitor_types_manageable, la permission du serveur qui décide du lien vers l'écran des types (settings.manage).
RSpec.describe "Formulaire de visite : types de l'entité et droit de les gérer (VIS-01, ADM-04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before do
    map_groups!(acme)
    create(:site, tenants: [ acme ])
    with_tenant(globex) { create(:visitor_type) }
  end

  def form_data(login)
    sign_in(login)
    get "/app/visits/new"
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  it "sans type pour l'entité : liste vide ; lien permis à l'administrateur, pas à la réception ni à l'hôte" do
    expect(form_data("b.keller").values_at("visitor_types", "visitor_types_manageable")).to eq([ [], true ])
    delete "/app/session"
    expect(form_data("a.martin").values_at("visitor_types", "visitor_types_manageable")).to eq([ [], false ])
    delete "/app/session"
    expect(form_data("d.favre").values_at("visitor_types", "visitor_types_manageable")).to eq([ [], false ])
  end

  it "avec un type de l'entité : il est proposé" do
    type = with_tenant(acme) { create(:visitor_type) }
    expect(form_data("a.martin")["visitor_types"].pluck("public_id")).to eq([ type.public_id ])
  end
end
