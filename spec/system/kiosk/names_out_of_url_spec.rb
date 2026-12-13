# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, KIO-09, SECU-02. (ordre d'Axionyx du 28/11, lot C) : la recherche de
# l'hôte à la borne partait en GET /kiosk/hosts?q=…, le nom d'employé tapé finissait dans l'adresse, donc dans les
# journaux d'accès du serveur et du proxy (les noms de visiteurs passent en POST depuis 5af14d5d). Toutes les requêtes
# émises par la tablette pendant la recherche de l'hôte et les identifications par e-mail (rendez-vous, départ ; V2-3 : plus
# de recherche de visiteur par nom) sont relevées : aucun nom ni adresse tapés, ni « q= », dans une adresse.
RSpec.describe "Kiosque : aucun nom tapé dans l'adresse d'une requête", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "hôte par nom, rendez-vous et départ par e-mail : la saisie part dans le corps, jamais dans l'adresse" do
    urls = []
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css("[data-testid='action-choice']")
    page.driver.with_playwright_page { |pw| pw.on("request", ->(request) { urls << request.url }) }

    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    click_button "Continuer"
    fill_in "host-query", with: "Favre"
    expect(page).to have_button("David Favre")
    visit "/kiosk"
    click_button "J'ai un rendez-vous"
    identify_by_email("marie.curie@exemple.ch")
    expect(page).to have_css("[role='alert']", text: "Aucun rendez-vous")
    visit "/kiosk"
    click_button "Je quitte le bâtiment"
    identify_by_email("lise.meitner@exemple.ch", field: "departure-email")
    expect(page).to have_css("[role='alert']", text: "Aucune arrivée")

    searches = urls.grep(%r{/kiosk/(hosts|arrivals/by_email|departures/by_email|expected|present)})
    expect(searches.map { |u| URI(u).path }.uniq).to contain_exactly("/kiosk/hosts", "/kiosk/arrivals/by_email", "/kiosk/departures/by_email")
    expect(urls.grep(/q=|email=|favre|curie|meitner|%40|@/i)).to eq([])
  end
end
