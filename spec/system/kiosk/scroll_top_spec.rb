# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-06, KIO-07, CDC §7.5. (ordre d'Axionyx du 28/11, lot C ; relecture du guide
# illustré) : sur « Merci, vous êtes enregistré·e » et « Confirmez votre départ », le haut du logo de l'entité était coupé par
# le bandeau : l'écran suivant gardait le défilement du précédent (le visiteur avait fait défiler la liste des résultats).
# Chaque nouvel écran (ou nouvel état d'un écran : confirmation du départ) s'ouvre en haut : défilement à 0, logo
# entièrement sous le bandeau de démonstration. Sur une borne étroite (390×844, 390×600), où la page défile encore.
RSpec.describe "Kiosque : chaque écran s'ouvre en haut, logo entier", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    map_groups!(acme)
    link = site.site_tenant_for(acme)
    link.logo.attach(io: StringIO.new(%(<svg xmlns="http://www.w3.org/2000/svg" width="300" height="100" viewBox="0 0 300 100"><rect width="300" height="100"/></svg>)),
                     filename: "logo.svg", content_type: "image/svg+xml")
    with_tenant(acme) do
      VisitorType.install_defaults!
      %w[Curie Curien Curiel Curion].each do |last|
        visitor = create(:visitor, first_name: "Marie", last_name: last, email: "#{last.downcase}@exemple.ch")
        visit = create(:visit, site: site, status: "arrived")
        create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
        create(:check_in, visit: visit, visitor: visitor, site: site)
      end
    end
  end

  def open_kiosk(height = 844)
    driven_by :ipad_portrait
    page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 390, height: height) }
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css("[data-testid='action-choice']")
    expect(page).to have_no_css("body > .flash", wait: 12)
  end

  def scroll_to_bottom = page.execute_script("window.scrollTo(0, document.documentElement.scrollHeight)")

  # Défilement de la page, et position du haut du logo par rapport au bas du bandeau de démonstration.
  def top_state
    page.evaluate_script(<<~JS)
      (() => { const banner = document.querySelector('.seuil-demo-banner'), logo = document.querySelector('[data-testid=logo]');
        return { scrolled: Math.round(window.scrollY),
                 logo_below_banner: Math.round(logo.getBoundingClientRect().top - (banner ? banner.getBoundingClientRect().bottom : 0)) >= 0 }; })()
    JS
  end

  # 390×600 : la confirmation du départ est plus haute que la fenêtre ; la page a défilé pendant la saisie de l'e-mail
  # (V2-3 : plus de liste de noms) et ne retombe pas à 0 seule.
  it "confirmation du départ : s'ouvre en haut, logo entier" do
    open_kiosk(600)
    click_button "Je quitte le bâtiment"
    fill_in "departure-email", with: "curion@exemple.ch"
    scroll_to_bottom
    expect(page.evaluate_script("window.scrollY")).to be > 0
    click_button "Valider"
    expect(page).to have_css("[data-testid='departure-confirm']")
    expect(top_state).to eq("scrolled" => 0, "logo_below_banner" => true)
  end

  it "récapitulatif après l'hôte choisi : s'ouvre en haut, logo entier" do
    open_kiosk
    click_button "Je n'ai pas de rendez-vous"
    click_button "Livreur"
    fill_in "Prénom", with: "Lise"
    fill_in "Nom", with: "Meitner"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    expect(page).to have_button("David Favre")
    scroll_to_bottom
    expect(page.evaluate_script("window.scrollY")).to be > 0
    click_button "David Favre"
    expect(page).to have_css("[data-testid='summary']")
    expect(top_state).to eq("scrolled" => 0, "logo_below_banner" => true)
  end
end
