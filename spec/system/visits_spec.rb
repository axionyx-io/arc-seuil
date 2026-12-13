# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : pré-enregistrer et suivre ses visites (VIS-01, VIS-02, VIS-09)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "laisse un hôte, sur smartphone, pré-enregistrer deux visiteurs pour lui-même et retrouver la visite" do
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 390, height: 844) }
    sign_in_through_ui("d.favre")
    click_link "Visites"
    click_link "Nouvelle visite"
    expect(page).to have_css("[data-testid='host-locked']", text: "David Favre")
    fill_in "Date", with: 3.days.from_now.to_date.iso8601
    fill_in "Motif", with: "Démonstration"
    within("[data-testid='visitors']") do
      find("input[aria-label='Prénom']").fill_in(with: "Marie")
      find("input[aria-label='Nom']").fill_in(with: "Curie")
      click_button "Ajouter un visiteur"
      all("input[aria-label='Nom']").last.fill_in(with: "Langevin")
    end
    click_button "Enregistrer la visite"
    within("[data-testid='visits']") { expect(page).to have_content("Marie Curie").and have_content("Langevin").and have_content("Attendue") }
    expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to be(true) # pas de défilement horizontal
  end

  it "laisse la réception choisir l'hôte parmi les collègues de l'entité" do
    sign_in_through_ui("a.martin")
    visit "/app#/visits/new"
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='host-chosen']", text: "David Favre")
    within("[data-testid='visitors']") { find("input[aria-label='Nom']").fill_in(with: "Curie") }
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "David Favre")
    expect(with_tenant(acme) { Visit.sole.host_user.login }).to eq("d.favre")
  end
end
