# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11 (enregistrer et révoquer les kiosques par code d'activation à usage unique ; voir leur
# statut : en ligne, dernière activité). Parcours : l'administrateur enregistre une tablette et génère son code ; la
# tablette (seconde session de navigateur) s'active ; l'accueil de l'administration la montre en ligne, puis hors ligne
# depuis sa dernière activité ; le même code ne resservira pas ; la révocation coupe la tablette.
RSpec.describe "Parcours : kiosques, du code d'activation à la révocation (ADM-11)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
  end

  def kiosk_row = find("[data-testid='kiosks'] tr[data-kiosk='Tablette du hall']")

  it "enregistre une tablette, l'active par un code à usage unique, suit son statut et la révoque" do
    sign_in_through_ui("b.keller")
    within("[data-testid='kiosk-form']") do
      fill_in "Nom de la tablette", with: "Tablette du hall"
      click_button "Enregistrer la tablette"
    end
    kiosk_row.click_button("Générer un code")
    code = kiosk_row.find("[data-testid='activation-code']").text

    Capybara.using_session(:tablette) do
      visit "/kiosk"
      fill_in "code", with: code
      click_button "Activer"
      expect(page).to have_css("[data-testid='kiosk-screen']")
    end
    page.refresh
    expect(kiosk_row.find("[data-testid='kiosk-status']")).to have_text("en ligne")

    with_tenant(acme) { Kiosk.find_by!(name: "Tablette du hall").update_columns(last_seen_at: 20.minutes.ago) } # tablette éteinte
    page.refresh
    # Dernière activité dans le fuseau du SITE (Europe/Zurich), quel que soit celui du navigateur (UTC ici).
    seen = with_tenant(acme) { Kiosk.find_by!(name: "Tablette du hall").last_seen_at.in_time_zone("Europe/Zurich").strftime("%H:%M") }
    expect(kiosk_row.find("[data-testid='kiosk-status']")).to have_text(/Hors ligne depuis .*#{seen}/)

    Capybara.using_session(:autre_tablette) do
      visit "/kiosk"
      fill_in "code", with: code
      click_button "Activer"
      expect(page).to have_no_css("[data-testid='kiosk-screen']") # code déjà utilisé : refusé
    end

    accept_confirm { kiosk_row.click_button("Révoquer") }
    expect(kiosk_row.find("[data-testid='kiosk-status']")).to have_text("révoqué")
    Capybara.using_session(:tablette) do
      visit "/kiosk"
      expect(page).to have_button("Activer") # la tablette révoquée revient à l'écran d'activation
    end
  end
end
