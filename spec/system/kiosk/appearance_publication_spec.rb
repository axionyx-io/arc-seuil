# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (part « appearance » branchée), V2-18 E1 (enregistrer — brouillon de mise en page ou
# couleur de l'entité changée en direct — ne change rien sur une tablette ouverte qui a une version publiée), E4 (la
# version publiée arrive seule au repos) ; contrôle G1 d'Axionyx ; variantes de la couleur de marque APPLIQUÉES (décisions
# du 02/12 20h12 et 21h07 : bouton sur la carte claire ≥ 3:1, sombre ≥ 4,5:1 sur la carte sombre RÉELLE #2D3035).
RSpec.describe "Kiosque : apparence publiée de la tablette (V2-17/18)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.where.not(key: "delivery").destroy_all # « sans rendez-vous » mène droit au formulaire (bouton principal)
    end
  end

  def primary_on_tablet = page.evaluate_script("getComputedStyle(document.querySelector('.kiosk-screen')).getPropertyValue('--primary')").strip

  def beat_at_rest
    sleep 21 # tablette au repos : 20 s sans toucher (V2-18)
    page.execute_script("window.dispatchEvent(new Event('online'))") # battement immédiat
    sleep 1.5
  end

  # Couleur de marque : une seule source, les réglages du site (regeste ac559e84) ; enregistrée, elle va au brouillon.
  def save_draft_primary(color)
    site_tenant.reload.update_settings!("colors" => { "primary" => color })
  end

  it "garde la couleur publiée malgré un brouillon et une couleur d'entité changés, puis prend la nouvelle à la publication" do
    with_tenant(acme) { acme.update!(colors: { "primary" => "#1f4e79" }) }
    with_tenant(acme) { KioskPublication.publish!(site_tenant, author: nil) }
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_button("J'ai un rendez-vous")
    expect(primary_on_tablet).to eq("#1f4e79")

    save_draft_primary("#ffd100")
    with_tenant(acme) { acme.update!(colors: { "primary" => "#7a1f1f" }) } # enregistré en direct, hors publication
    beat_at_rest
    expect(primary_on_tablet).to eq("#1f4e79")

    with_tenant(acme) { KioskPublication.publish!(site_tenant, author: nil) }
    beat_at_rest
    expect(primary_on_tablet).to eq("#ffd100")
  end

  def button_background
    page.evaluate_script("getComputedStyle(document.querySelector('.kiosk-choice--primary')).backgroundColor")
  end

  # Revue g3 (235a6e23) : la couleur calculée se relit jusqu'à la valeur attendue (changement de thème appliqué).
  def expect_button_background(rgb)
    deadline = Time.current + 5
    value = button_background
    until value == rgb || Time.current > deadline
      sleep 0.1
      value = button_background
    end
    expect(value).to eq(rgb)
  end

  def color_scheme(scheme)
    page.driver.with_playwright_page { |pw| pw.emulate_media(colorScheme: scheme) }
  end

  it "applique la variante de l'usage : bandeau tel quel, bouton clair et bouton sombre conformes" do
    with_tenant(acme) { acme.update!(colors: { "primary" => "#ffd100" }) }
    with_tenant(acme) { KioskPublication.publish!(site_tenant, author: nil) }
    activate_kiosk(create(:kiosk, site: site))
    color_scheme("light")
    click_button "Je n'ai pas de rendez-vous"
    expect(primary_on_tablet).to eq("#ffd100") # bandeau : la couleur de marque telle quelle
    expect_button_background("rgb(176, 144, 0)") # #b09000 : bouton sur la carte claire, 3:1 au moins
    color_scheme("dark")
    expect_button_background("rgb(255, 209, 0)") # #ffd100 lisible tel quel sur #2D3035

    with_tenant(acme) do
      save_draft_primary("#1a56a0")
      KioskPublication.publish!(site_tenant, author: nil)
    end
    visit "/kiosk" # nouvelle page : la version publiée est lue au chargement
    click_button "Je n'ai pas de rendez-vous"
    expect_button_background("rgb(93, 153, 229)") # #5d99e5 : variante sombre de #1A56A0
    color_scheme("light")
    expect_button_background("rgb(26, 86, 160)") # #1A56A0 conforme sur la carte claire : gardée
  end
end
