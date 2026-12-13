# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-03 (paramétrer chaque site : logo, couleurs, textes, règlements, fuseau horaire), ADM-06
# (personnaliser l'écran du kiosque : couleurs, logo, image de fond, textes de bienvenue et de fin). Parcours de bout en
# bout : l'administrateur règle le site dans « Sites » ; la tablette du site, activée ensuite, montre chaque réglage ;
# le fuseau choisi régit l'heure saisie d'une nouvelle visite. Depuis le point 18 de la V2 (décisions Axionyx 23h46 et
# 01h49 du 03/12, V2-18 E1) : la couleur enregistrée part au BROUILLON ; la tablette garde celle qu'elle servait jusqu'à
# « Publier », puis prend la nouvelle ; de même pour le logo et le fond (V2-17 F, décision 03h52). Les deux cas sont
# prouvés ici.
RSpec.describe "Parcours : thème et réglages d'un site, jusqu'au kiosque (ADM-03, ADM-06)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:files) { Rails.root.join("spec/fixtures/files/theme") }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "internal", active: true, title_i18n: { "fr" => "Règlement interne" })
      create(:policy, kind: "safety", active: true, title_i18n: { "fr" => "Sécurité du site" })
    end
  end

  def set_color(id, value)
    page.execute_script("const i = document.getElementById(arguments[0]); i.value = arguments[1]; i.dispatchEvent(new Event('input'));", id, value)
  end

  it "règle couleurs, logo, fond, textes, règlements et fuseau du site, et la tablette les applique" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Sites" }
    click_link "Acme — siège"
    select "Europe/London", from: "Fuseau horaire"
    within("[data-testid='theme']") do
      set_color("color-primary", "#7a1f3d")
      attach_file "Logo (PNG, JPEG ou SVG, 2 Mo)", files.join("logo.svg")
      attach_file "Image de fond (PNG ou JPEG, 5 Mo)", files.join("fond.png")
      type_rich("welcome", "Bienvenue au siège d'Acme") # éditeur riche (V2 point 15)
      type_rich("farewell", "Merci et bonne visite chez Acme")
    end
    within("[data-testid='site-policies']") { uncheck "Règlement interne" }
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")

    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    expect(page).to have_content("Heure (Europe/London)")

    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css("[data-testid='welcome']")
    expect(page).to have_no_content("Bienvenue au siège d'Acme") # enregistré, pas publié (part « texts », lot 3)
    # Logo et fond font partie de l'apparence (DECISIONS 03h52, V2-17 F) : enregistrés, ils attendent « Publier ».
    expect(page).to have_no_css("img[data-testid='logo']")
    screen = "document.querySelector('[data-testid=kiosk-screen]')"
    expect(page.evaluate_script("#{screen}.style.getPropertyValue('--primary')")).to eq("#123456") # enregistré, pas publié

    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }
    visit "/kiosk"
    expect(page).to have_css("[data-testid='welcome']", text: "Bienvenue au siège d'Acme")
    expect(page.evaluate_script("#{screen}.style.getPropertyValue('--primary')")).to eq("#7a1f3d") # publié
    expect(page).to have_css("img[data-testid='logo']")
    expect(page.evaluate_script("#{screen}.style.getPropertyValue('--kiosk-background')")).to include("url(")

    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    click_button "Continuer"
    fill_in "host-query", with: "Kel"
    click_button "Beat Keller"
    expect(page).to have_css("[data-testid='policy-text']", text: "Sécurité du site")
    expect(page).to have_no_content("Règlement interne")
    read_policy_to_end
    sign_on_pad
    click_button "J'ai lu et j'accepte"
    expect(page).to have_css("[data-testid='farewell']", text: "Merci et bonne visite chez Acme")
  end
end
