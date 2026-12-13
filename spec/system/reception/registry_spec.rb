# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Réception : registre du site (REC-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    map_groups!(acme)
    [ [ acme, "Curie", "arrived" ], [ acme, "Langevin", "expected" ], [ globex, "Planck", "expected" ] ].each do |tenant, name, status|
      with_tenant(tenant) do
        visit_record = create(:visit, site: hall, scheduled_at: Time.current, status: status)
        create(:visit_visitor, visit: visit_record, visitor: create(:visitor, first_name: "Marie", last_name: name), status: status)
      end
    end
    [ acme, globex ].each do |tenant|
      site_tenant = hall.site_tenant_for(tenant)
      site_tenant.update!(settings: site_tenant.site_settings.merge(shared_registry: true).to_h)
    end
  end

  it "affiche les visites des deux entités de l'accueil commun, filtrables, sans défilement horizontal sur tablette" do
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 820, height: 1180) }
    sign_in_through_ui("a.martin")
    within("nav.tabbar") { click_link "Registre" } # iPad en portrait (< 900 px) : navigation par onglets (ADR-0027)
    within("[data-testid='registry-rows']") do
      expect(page).to have_content("Marie Curie").and have_content("Marie Langevin").and have_content("Marie Planck")
      expect(page).to have_css("tr[data-tenant='Globex SA']", text: "Planck")
    end
    select "Arrivée", from: "Statut"
    within("[data-testid='registry-rows']") do
      expect(page).to have_content("Marie Curie")
      expect(page).to have_no_content("Planck")
    end
    expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to be(true)
  end

  # ADR-0027 : un nom n'est jamais coupé avec « … » (deux homonymes numérotés resteraient indiscernables), ni dans les
  # prochaines arrivées de l'accueil ni dans le registre ; seule la société est abrégée.
  # Pour chaque élément du sélecteur qui contient le texte : true s'il est affiché en entier (ni débordement masqué, ni « … »).
  def shown_in_full(selector, text)
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll(#{selector.to_json})].filter((e) => e.textContent.includes(#{text.to_json}))
        .map((e) => e.scrollWidth <= e.clientWidth && getComputedStyle(e).textOverflow !== "ellipsis")
    JS
  end

  it "affiche les noms longs en entier dans l'accueil et le registre, sur iPad et sur téléphone", :midday do
    long_name = "Wolfeschlegelsteinhausen-Bergerdorff von Hohenzollern-Sigmaringen 19"
    with_tenant(acme) do
      visit_record = create(:visit, site: hall, scheduled_at: 1.hour.from_now, status: "expected")
      create(:visit_visitor, visit: visit_record, visitor: create(:visitor, first_name: "Anne-Sophie", last_name: long_name))
    end
    sign_in_through_ui("a.martin")
    [ { width: 1024, height: 768 }, { width: 390, height: 844 } ].each do |size|
      page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(**size) }
      visit "/app"
      expect(page).to have_css(".next-who strong", text: long_name)
      expect(shown_in_full(".next-who strong", long_name)).to eq([ true ])
      visit "/app#/registry"
      expect(page).to have_css(".cell-person strong", text: long_name)
      expect(shown_in_full(".cell-person strong", long_name)).to eq([ true ])
      expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to be(true)
    end
  end
end
