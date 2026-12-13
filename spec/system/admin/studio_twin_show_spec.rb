# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14 (Studio, onglet Parcours), V2-17 (jumeau de tablette), contrat du jumeau et de la publication §8
# (poignée twin : push, show, play). CI d'assemblage d4fd8d94 (07/12, ligne B) : F passait une poignée { push } seule,
# le choix d'une station appelait twin.show → TypeError, l'inspecteur ne s'ouvrait pas.
RSpec.describe "Studio : le jumeau montre l'écran de la station choisie, l'accueil au changement d'onglet", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "internal", version: 1, active: true, validity_days: 365)
    end
  end

  def twin_screen
    within_frame(find("iframe.tablet-twin__screen", wait: 10)) { find("#kiosk [data-screen]", wait: 10)["data-screen"] }
  end

  def twin_screen_eventually(expected)
    10.times { break if twin_screen == expected; sleep 0.3 }
    twin_screen
  end

  it "station choisie → son écran dans le jumeau, inspecteur ouvert, sans erreur ; Apparence → accueil ; retour → de nouveau la station" do
    sign_in_through_ui("b.keller")
    open_studio_journey("Visiteur")
    expect(twin_screen_eventually("welcome")).to eq("welcome")

    choose_station("Document à signer")
    expect(page).to have_css("[data-testid='journey-inspector']").and have_css("[data-testid='journey-remove']")
    expect(twin_screen_eventually("policy")).to eq("policy")

    choose_station("Formulaire")
    expect(twin_screen_eventually("form")).to eq("form")

    within(".studio-tabs") { click_button "Apparence" }
    expect(page).to have_css("[data-testid='appearance-tab']")
    expect(twin_screen_eventually("welcome")).to eq("welcome")

    within(".studio-tabs") { click_button "Parcours" }
    expect(page).to have_css("[data-testid='journey-line'] [role='treeitem']", minimum: 3)
    choose_station("Formulaire")
    expect(twin_screen_eventually("form")).to eq("form")
  end
end
