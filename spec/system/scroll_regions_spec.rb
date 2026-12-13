# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo").to_s

# Exigences couvertes : §7.5 (accessibilité WCAG 2.1 AA). Audit de recette du 17/11 (ROUGE) : axe
# « scrollable-region-focusable » (serious) sur le tableau défilant du Journal, inatteignable au clavier. Famille : toute
# région défilante du back-office passe par ScrollRegion (tabindex 0, role « region », nom = titre du tableau). Les
# écrans sont remplis et vus à 390 px, où les tableaux débordent ; axe ne signale ce défaut que sur une région qui
# déborde sans contenu focalisable, d'où le contrôle de structure en plus d'axe. Contre-épreuve : sur 2e7f4049, ces
# exemples échouent (aucun tabindex, aucun nom).
RSpec.describe "Régions défilantes du back-office (WCAG 2.1 AA, §7.5)", :roles, type: :system do
  let(:acme) { Tenant.find_by!(slug: "acme") }
  let(:site) { Site.find_by!(name: "Acme SA — siège") }

  # Écran → nombre de régions défilantes attendues une fois rempli (11 écrans, 12 régions).
  let(:screens) do
    { "/" => 1, "/audit" => 1, "/watchlist" => 1, "/registry" => 1, "/presence" => 1, "/emergency" => 1,
      "/admin/api_tokens" => 1, "/admin/notifications" => 1, "/admin/retention" => 1, "/admin/roles" => 2,
      "/admin/data_subjects" => 1 }
  end

  before do
    Seuil::Seeds::Demo.new.run
    ActsAsTenant.with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA")
      create(:check_in, visit: create(:visit, site: site), site: site, visitor: visitor)
      create(:watchlist_entry, first_name: "Raymond", last_name: "Fictif", kind: "banned", reason: "Exemple")
      create(:notification)
      ApiToken.issue!(tenant: acme, name: "Intranet", scopes: %w[read])
    end
  end

  def open_screen(route)
    visit "/app#{route == '/' ? '' : "##{route}"}"
    expect(page).to have_css("main", wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
    return unless route == "/admin/data_subjects"

    fill_in "Nom, nom complet ou entreprise (en entier)", with: "Radium SA"
    click_button "Rechercher"
  end

  it "rend chaque tableau défilant focalisable et nommé, sans violation axe sérieuse, sur les 11 écrans à 390 px" do
    driven_by :mobile
    sign_in_through_ui("b.keller")
    screens.each do |route, count|
      open_screen(route)
      regions = all(".table-scroll", count: count, wait: 10)
      regions.each do |region|
        expect([ region["tabindex"], region["role"] ]).to eq([ "0", "region" ]), "#{route} : région sans tabindex ou rôle"
        expect(region["aria-label"]).to be_present, "#{route} : région sans nom"
      end
      expect_accessible("390 px #{route}")
    end
  end

  it "laisse défiler au clavier le Journal (constat de l'audit) : la région prend le focus" do
    driven_by :mobile
    sign_in_through_ui("b.keller")
    open_screen("/audit")
    region = find(".table-scroll")
    region.click
    page.driver.with_playwright_page { |pw| pw.evaluate("document.querySelector('.table-scroll').focus()") }
    expect(page.evaluate_script("document.activeElement.classList.contains('table-scroll')")).to be(true)
    expect(page.evaluate_script("document.activeElement.getAttribute('aria-label')")).to eq("Journal")
    expect(axe_violations.map { |v| v[:id] }).not_to include("scrollable-region-focusable")
  end
end
