# frozen_string_literal: true

require "rails_helper"

# URG-02 / URG-04 : déclenchement d'un exercice par appui maintenu (Q-L2-7), bandeau EXERCICE, chronomètre qui avance,
# liste d'urgence du site entier pendant l'évacuation (Q-L2-2), fin explicite.
RSpec.describe "Sécurité : exercice d'évacuation (URG-01, URG-02, URG-04)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "Marie", last_name: "Curie")) }
    with_tenant(globex) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "Max", last_name: "Planck")) }
  end

  def hold(selector, ms)
    page.driver.with_playwright_page do |playwright|
      box = playwright.locator(selector).bounding_box
      playwright.mouse.move(box["x"] + 20, box["y"] + 20)
      playwright.mouse.down
      sleep ms / 1000.0
      playwright.mouse.up
    end
  end

  it "ignore un appui bref, lance l'exercice par un appui maintenu, montre tout le site et un chronomètre qui avance" do
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Urgence" } # menu principal (l'accueil a aussi ces actions)
    within("[data-testid='emergency-rows']") { expect(page).to have_content("Marie Curie").and have_no_content("Planck") }
    expect(page).to have_link("Imprimer la liste (PDF)", href: "/app/emergency.pdf?site=#{hall.public_id}")
    hold("[data-testid='hold-button']", 400)
    expect(page).to have_no_css("[data-testid='banner-drill']")
    hold("[data-testid='hold-button']", 1800)
    expect(page).to have_css("[data-testid='banner-drill']", text: "EXERCICE")
    within("[data-testid='emergency-rows']") { expect(page).to have_content("Marie Curie").and have_content("Max Planck") }
    first = find("[data-testid='chrono']").text
    sleep 2.1
    expect(find("[data-testid='chrono']").text).not_to eq(first)
    expect(page).to have_css("[data-testid='counters']", text: "2").and have_css("[data-action='roll-call']", count: 1)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/poste-urgence-exercice.png").to_s, animations: "disabled") }
    accept_confirm { click_button "Terminer l'évacuation" }
    expect(page).to have_no_css("[data-testid='banner-drill']")
  end
end
