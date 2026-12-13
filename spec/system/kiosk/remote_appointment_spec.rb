# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-14, V2-3 ; défaut du geste réel sur 57028c3e et décision d'Axionyx de 00h05 : sur le
# TÉLÉPHONE (session sans contact), « J'ai un rendez-vous » ne propose AUCUN champ e-mail (la recherche par e-mail y est
# fermée, 22h00 et 22h28) ; il explique « Ouvrez le lien de votre invitation reçu par e-mail, ou scannez son QR code à la
# tablette d'accueil » et offre « Je n'ai pas mon invitation », qui mène au parcours d'un nouveau visiteur. « Je suis déjà
# venu·e » et « Je quitte le bâtiment » restent grisés au téléphone (motif existant du KIO-14).
RSpec.describe "Kiosque : « J'ai un rendez-vous » sur le téléphone (KIO-14, V2-3)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def decode(src)
    page.driver.with_playwright_page do |pw|
      blank = pw.context.new_page
      blank.add_script_tag(path: Rails.root.join("node_modules/qr-scanner/qr-scanner.legacy.min.js").to_s)
      data = blank.evaluate("(src) => QrScanner.scanImage(src, { returnDetailedScanResult: true }).then((r) => r.data)", arg: src)
      blank.close
      data
    end
  end

  it "explique le lien ou le QR de l'invitation, sans champ e-mail, et mène au nouveau visiteur" do
    activate_kiosk(kiosk)
    click_button "Continuer sur mon téléphone"
    url = decode(find("[data-testid='remote-qr'] img")[:src])
    Capybara.using_session(:phone) do
      page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 390, height: 844) }
      visit URI(url).request_uri
      expect(page).to have_button("Je suis déjà venu·e", disabled: true)
      expect(page).to have_button("Je quitte le bâtiment", disabled: true)
      click_button "J'ai un rendez-vous"
      expect(page).to have_css("[data-testid='remote-appointment']",
                               text: "Ouvrez le lien de votre invitation reçu par e-mail, ou scannez son QR code à la tablette d'accueil")
      expect(page).to have_no_field("appointment-email").and have_no_button("Valider")
      expect(page).to have_no_text("Aucun rendez-vous")
      expect_accessible("téléphone : rendez-vous sans champ e-mail")
      click_button "Je n'ai pas mon invitation"
      expect(page).to have_button("Livreur")
    end
  end
end
