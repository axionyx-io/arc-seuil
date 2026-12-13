# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-14 (enregistrement sans contact) : la tablette affiche un QR ; le téléphone du visiteur
# (second navigateur) le décode, fait le parcours et l'arrivée est enregistrée au nom du kiosque ; rien ne reste ni ne
# revient sur la tablette ; le QR ne sert qu'une fois ; le jeton quitte la barre d'adresse (audit neutre du 26/11).
RSpec.describe "Kiosque : continuer sur son téléphone (KIO-14)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  # Décode le QR affiché par la tablette avec qr-scanner (bibliothèque du kiosque), dans une page vierge.
  def decode(src)
    page.driver.with_playwright_page do |pw|
      blank = pw.context.new_page
      blank.add_script_tag(path: Rails.root.join("node_modules/qr-scanner/qr-scanner.legacy.min.js").to_s)
      data = blank.evaluate("(src) => QrScanner.scanImage(src, { returnDetailedScanResult: true }).then((r) => r.data)", arg: src)
      blank.close
      data
    end
  end

  # Parcours du livreur sans rendez-vous, sur un écran de téléphone (390 × 844) ; ni départ ni nouveau QR proposés.
  def arrive_on_phone(path)
    page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 390, height: 844) }
    visit path
    expect(page).to have_no_button("Continuer sur mon téléphone")
    # Audit neutre du 26/11 (sécurité visible) : le jeton ne reste pas dans la barre d'adresse du téléphone.
    expect(page).to have_current_path("/visit/kiosk", ignore_query: false)
    expect_accessible("téléphone : parcours sans contact")
    expect(page).to have_button("Je quitte le bâtiment", disabled: true)
    click_button "Je n'ai pas de rendez-vous"
    click_button "Livreur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre")
    click_button "Terminer" # V2-5 : plus de retour seul après 15 s
    expect(page).to have_css("[data-testid='remote-done']")
  end

  it "affiche un QR sur la tablette ; le téléphone fait le parcours et l'arrivée est enregistrée au nom du kiosque" do
    activate_kiosk(kiosk)
    click_button "Continuer sur mon téléphone"
    src = find("[data-testid='remote-qr'] img")[:src]
    expect_accessible("kiosque : QR sans contact") # WCAG 2.1 AA
    url = decode(src)
    expect(url).to include("/visit/kiosk?token=")
    click_button "Fermer"
    expect(page).to have_css("[data-testid='action-choice']") # la tablette revient à l'accueil, sans rien de plus

    Capybara.using_session(:phone) { arrive_on_phone(URI(url).request_uri) }
    expect([ with_tenant(acme) { CheckIn.sole }.kiosk, page.has_no_content?("Curie") ]).to eq([ kiosk, true ]) # rien sur la tablette

    Capybara.using_session(:phone2) do
      visit URI(url).request_uri
      expect(page).to have_no_css("[data-testid='action-choice']") # QR déjà utilisé : refus neutre
    end
  end
end
