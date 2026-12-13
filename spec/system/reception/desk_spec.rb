# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Réception : arrivée et départ au poste d'accueil (REC-04)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:policy, kind: "internal", version: 1, active: true, title_i18n: { "fr" => "Règlement interne" })
      visit_record = create(:visit, site: site, visitor_type: type, scheduled_at: Time.current)
      create(:visit_visitor, visit: visit_record, visitor: create(:visitor, first_name: "Marie", last_name: "Curie"))
    end
  end

  it "marque l'arrivée d'un attendu après signature au doigt sur la tablette de la réception, puis son départ" do
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 1024, height: 768) }
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" } # menu principal (l'accueil a aussi ces actions)
    within("[data-testid='registry-rows']") { click_button "Enregistrer l'arrivée" }
    within("[data-testid='desk-policy']") do
      expect(page).to have_content("Règlement interne")
      canvas = find("[data-testid='signature-pad']")
      page.driver.with_playwright_page do |playwright|
        box = playwright.locator("[data-testid='signature-pad']").bounding_box
        playwright.mouse.move(box["x"] + 20, box["y"] + 40)
        playwright.mouse.down
        12.times { |i| playwright.mouse.move(box["x"] + 30 + (i * 15), box["y"] + 40 + ((i % 3) * 12), steps: 4) }
        playwright.mouse.up
      end
      expect(canvas).to be_visible
      click_button "Enregistrer l'arrivée"
    end
    expect(page).to have_css("[role='status']", text: "Arrivée enregistrée")
    within("[data-testid='registry-rows']") do
      expect(page).to have_content("Arrivée")
      accept_confirm(/Marie Curie/) { click_button "Enregistrer le départ" } # confirmation avant le départ (audit neutre du 26/11)
    end
    expect(page).to have_css("[role='status']", text: "Départ enregistré : Marie Curie")
    with_tenant(acme) { expect(Signature.pluck(:via)).to eq([ "desk" ]) }
  end

  it "enregistre un visiteur sans rendez-vous, règlement remis sur papier" do
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" } # menu principal (l'accueil a aussi ces actions)
    click_button "Visiteur sans rendez-vous"
    within("[data-testid='desk-walk-in']") do
      find("[data-field='first_name'] input").fill_in(with: "Lise")
      find("[data-field='last_name'] input").fill_in(with: "Meitner")
      fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
      click_button "David Favre"
      click_button "Enregistrer l'arrivée"
    end
    within("[data-testid='desk-policy']") do
      check "Règlement remis et signé sur papier"
      click_button "Enregistrer l'arrivée"
    end
    expect(page).to have_css("[role='status']", text: "David Favre")
    within("[data-testid='registry-rows']") { expect(page).to have_content("Lise Meitner") }
  end
end
