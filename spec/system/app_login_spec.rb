# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : connexion puis tableau Vue (SECU-03, ADM-11)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:kiosk, site: create(:site, name: "Acme — siège", tenants: [ acme ]), name: "Tablette Acme")
  end

  it "connecte un administrateur de l'annuaire, affiche ses kiosques et génère un code d'activation" do
    visit "/app"
    fill_in "Identifiant", with: "b.keller"
    fill_in "Mot de passe", with: "acme-demo-password"
    click_button "Continuer"

    expect(page).to have_css("[data-testid='signed-in']", text: "Beat Keller")
    expect(page).to have_content("Acme SA")
    within("[data-testid='kiosks']") do
      expect(page).to have_content("Tablette Acme")
      click_button "Générer un code"
      expect(page).to have_css("[data-testid='activation-code']", text: /\A[A-Z2-9]{8}\z/)
    end

    find("[data-testid='account-menu']").click # déconnexion par le menu du compte (coque ADR-0027)
    click_button "Se déconnecter"
    expect(page).to have_content("Vous êtes déconnecté·e.")
    expect(page).to have_field("Identifiant")
  end
end
