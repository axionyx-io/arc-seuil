# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : CDC §7.5 (ergonomie), ADM-01 (refonte visuelle 27/11, point 21 « zéro plantage », constat du
# robot de parcours « zéro plantage » : une adresse inconnue du back-office, #/nexiste-pas, laissait la zone
# principale VIDE). L'écran dit maintenant que l'adresse ne mène à aucun écran et ramène à l'accueil, dans chaque langue.
RSpec.describe "Adresse inconnue du back-office (§7.5)", type: :system do
  before { Seuil::Seeds::Demo.new.run }

  it "affiche un message et un lien vers l'accueil, jamais une page blanche" do
    sign_in_through_ui("b.keller")
    expect(page).to have_css("[data-testid='signed-in']")
    visit "/app#/nexiste-pas"
    within("main") do
      expect(page).to have_css("[data-testid='not-found'] h1", text: "Écran introuvable")
      click_link "Retour à l'accueil"
    end
    expect(page).to have_css("[data-testid='home-kpis'], [data-testid='first-steps']")
    expect(page).to have_no_css("[data-testid='not-found']")
    visit "/app?locale=de#/gibt-es-nicht"
    expect(page).to have_css("[data-testid='not-found'] h1", text: "Bildschirm nicht gefunden")
    expect_accessible("adresse inconnue")
  end
end
