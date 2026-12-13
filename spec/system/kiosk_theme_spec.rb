# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-06, KIO-01, §7.5-c (logo de la borne avec texte de remplacement, audit neutre du 26/11) ;
# V2-18 E1 (enregistrer n'est pas publier). Depuis le point 18 de la V2 (décisions Axionyx 23h46 et 01h49 du 03/12) :
# une couleur changée dans les réglages du site part au BROUILLON ; la tablette garde ce qu'elle servait jusqu'à
# « Publier », puis montre la nouvelle couleur. Les deux cas sont prouvés ici, au même niveau d'exigence.
RSpec.describe "Kiosque : thème par entité sur un accueil partagé (ADM-06, KIO-01)", type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex, colors: { "primary" => "#2e7d32" }) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall, name: "Tablette hall") }
  let(:acme_link) { hall.site_tenant_for(acme) }

  before do
    acme_link.update_settings!(colors: { "primary" => "#7a1f3d" }, texts: { "welcome" => { "fr" => "Bienvenue chez Acme", "en" => "Welcome to Acme" } })
    acme_link.logo.attach(io: StringIO.new(%(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 4"><rect width="4" height="4"/></svg>)),
                          filename: "logo.svg", content_type: "image/svg+xml")
  end

  def screen_primary
    page.evaluate_script("document.querySelector('[data-testid=kiosk-screen]').style.getPropertyValue('--primary')")
  end

  def open_acme(welcome: "Bienvenue chez Acme")
    code = kiosk.issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"
    click_button "Acme SA"
    expect(page).to have_css("[data-testid='welcome']", text: welcome)
  end

  it "enregistré, pas publié : la tablette garde la couleur et le texte d'accueil qu'elle servait" do
    open_acme(welcome: "Bienvenue")
    expect(page).to have_no_content("Bienvenue chez Acme") # part « texts » (lot 3) : texte publié seulement
    expect(screen_primary).to eq("#123456") # couleur de l'entité, servie avant le changement des réglages
  end

  it "publié : affiche le logo, la couleur et le texte d'accueil d'Acme, puis le thème propre à Globex" do
    with_tenant(acme) { KioskPublication.publish!(acme_link.reload, author: nil) }
    open_acme
    # Texte de remplacement du logo (audit neutre du 26/11, accessibilité : logo sans texte), traduit.
    expect(page).to have_css("img[data-testid='logo'][alt='Logo Acme SA']")
    expect(screen_primary).to eq("#7a1f3d")
    click_button "English"
    expect(page).to have_css("[data-testid='welcome']", text: "Welcome to Acme")

    click_button "Change company"
    click_button "Globex SA"
    expect(page).to have_css("[data-testid='welcome']", text: "Welcome")
    expect(page).to have_no_css("img[data-testid='logo']")
    expect(screen_primary).to eq("#2e7d32")
  end
end
