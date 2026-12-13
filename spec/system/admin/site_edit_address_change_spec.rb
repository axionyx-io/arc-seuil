# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-03
# Audit neutre du 26/11 (« page figée », fiche d'un site) : en passant d'un site à un autre par l'adresse
# sans recharger, l'écran gardait le premier site et l'enregistrement écrasait le second avec ses réglages.
RSpec.describe "Administration : fiche d'un site ouverte par l'adresse", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:siege) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:atelier) { create(:site, name: "Acme — atelier", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "affiche et enregistre le site de l'adresse, sans toucher au précédent" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{siege.public_id}"
    expect(page).to have_field("Nom du site", with: "Acme — siège")
    execute_script("window.location.hash = '#/admin/sites/#{atelier.public_id}'")
    expect(page).to have_field("Nom du site", with: "Acme — atelier")
    fill_in "Nom du site", with: "Acme — atelier rénové"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect([ siege.reload.name, atelier.reload.name ]).to eq([ "Acme — siège", "Acme — atelier rénové" ])
  end
end
