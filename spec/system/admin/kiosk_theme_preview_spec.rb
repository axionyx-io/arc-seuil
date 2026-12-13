# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-01, ADM-03, ADM-06, KIO-01 (refonte visuelle 27/11, points 22 et 23 : personnaliser le
# kiosque PAR L'INTERFACE avec un aperçu en direct avant d'enregistrer ; contraste dit en clair, jamais une bande
# rouge ; nom et couleur de l'entité réglés par l'écran « Entité »).
RSpec.describe "Administration : aperçu en direct de l'accueil du kiosque", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#0b5a73" }) }
  let!(:hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:logo) { Rails.root.join("spec/fixtures/files/theme/logo.svg") }

  before { map_groups!(acme) }

  def band_colors = page.evaluate_script("(() => { const s = getComputedStyle(document.querySelector('[data-testid=preview-band]')); return [s.backgroundColor, s.color]; })()")

  it "montre le bandeau aux couleurs choisies et le texte qui y sera posé, sans bande rouge ni couleur d'accent" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{hq.public_id}"
    within("[data-testid='theme']") do
      expect(page).to have_css("[data-testid='preview-wordmark']", text: "Acme SA") # pas de logo : logo texte
      # Couleur d'accent sans effet depuis ADR-0027 (étape 3 : l'accent suit la principale) : plus proposée à l'écran.
      expect(page).to have_no_field("color-accent")
      find_field("color-primary").fill_in(with: "#1e9183")
      expect(band_colors).to eq([ "rgb(30, 145, 131)", "rgb(0, 0, 0)" ])
      # Rapport et minimum écrits à la française.
      expect(page).to have_css("[data-testid='contrast-primary']", text: "Texte du bandeau : noir, contraste 5,43:1 (au moins 4,5:1).")
      expect(page).to have_no_css(".flash--alert")
    end
    expect(hq.site_tenant_for(acme).reload.site_settings.to_h["colors"]).to eq({}) # rien d'envoyé avant « Enregistrer »
  end

  it "montre le texte d'accueil dans chaque langue et le logo choisi avant d'enregistrer, puis les enregistre" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{hq.public_id}"
    within("[data-testid='theme']") do
      # Accueil en contenu riche depuis le point 15 (f4d21fcd) : onglet de la langue, éditeur, saisie (RichFieldHelpers).
      type_rich("welcome", "Bienvenue à l'accueil", locale: "fr")
      type_rich("welcome", "Willkommen am Empfang", locale: "de")
      expect(page).to have_css("[data-testid='preview-welcome']", text: "Bienvenue à l'accueil")
      find("[data-testid='preview-locale-de']").click
      expect(page).to have_css("[data-testid='preview-welcome']", text: "Willkommen am Empfang")
      attach_file "theme-logo", logo
      expect(page).to have_css("[data-testid='preview-logo'][src^='blob:']")
    end
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    settings = hq.site_tenant_for(acme).reload
    expect([ settings.site_settings.texts["welcome"]["de"], settings.logo.attached? ]).to eq([ "Willkommen am Empfang", true ])
    # Le document riche est enregistré à côté du texte brut (le texte brut en est tiré).
    expect(settings.site_settings.to_h.dig("texts_doc", "welcome").keys).to contain_exactly("fr", "de")
    expect_accessible("fiche du site, aperçu du kiosque")
  end

  it "règle le nom et la couleur de l'entité à l'écran « Entité », aperçu compris" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/tenant"
    fill_in "tenant-name", with: "Acme Horlogerie SA"
    find_field("tenant-color-primary").fill_in(with: "#1e9183")
    expect(page).to have_css("[data-testid='preview-wordmark']", text: "Acme Horlogerie SA")
    expect(band_colors).to eq([ "rgb(30, 145, 131)", "rgb(0, 0, 0)" ])
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect([ acme.reload.name, acme.colors ]).to eq([ "Acme Horlogerie SA", { "primary" => "#1e9183" } ])
    expect_accessible("écran Entité, aperçu du kiosque")
  end
end
