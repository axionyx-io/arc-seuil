# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 F, DECISIONS Axionyx 03/12 04h17 (contraste du logo) : jamais de refus ; un second logo
# « pour l'autre fond » est pris automatiquement, zone par zone, là où il contraste mieux avec le fond, sur la tablette
# comme dans le jumeau du Studio ; sous 3:1, le Studio avertit et dit quoi faire.
RSpec.describe "Logo : le plus lisible sur le fond de sa zone, avertissement sous 3:1 (DECISIONS 04h17)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }

  def svg_logo(fill)
    %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 20"><rect width="40" height="20" fill="#{fill}"/></svg>)
  end

  def attach_logo(kind, fill)
    site_tenant.public_send(kind).attach(io: StringIO.new(svg_logo(fill)), filename: "#{kind}.svg", content_type: "image/svg+xml")
  end

  def publish_template(template)
    with_tenant(acme) do
      layout = KioskLayout.draft_for(site_tenant)
      document = KioskLayoutDocument.from_theme(site_tenant).deep_dup
      document["orientations"].each_value { |o| o["template"] = template }
      layout.document = document
      layout.save!
      KioskPublication.publish!(site_tenant.reload, author: nil)
    end
  end

  def logo_variant
    expect(page).to have_css("img[data-testid='logo'][data-logo-contrast]:not(.kiosk-logo--pending)")
    find("img[data-testid='logo']")["data-logo-variant"]
  end

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    attach_logo(:logo, "#ffffff") # logo blanc, fait pour la colonne de marque
  end

  it "prend le second logo (foncé) sur fond clair, garde le logo blanc sur la colonne de marque" do
    attach_logo(:logo_alt, "#111111")
    publish_template("centered") # en-tête sans fond de marque : fond clair de l'écran
    page.current_window.resize_to(1024, 768)
    activate_kiosk(create(:kiosk, site: site))
    visit "/kiosk"
    expect(logo_variant).to eq("alt")

    publish_template("split") # colonne de marque #1f6f78 : le blanc se voit mieux
    visit "/kiosk"
    expect(logo_variant).to eq("main")
  end

  # Geste F a68c09ef (relecture2 07/12 20h29, F-1) : le choix est refait quand le gabarit change SANS rechargement
  # (orientation de la tablette, publication reçue, choix du Studio), jamais gardé de l'ancien fond.
  def publish_by_orientation(landscape:, portrait:)
    with_tenant(acme) do
      layout = KioskLayout.draft_for(site_tenant)
      document = KioskLayoutDocument.from_theme(site_tenant).deep_dup
      document["orientations"]["landscape"]["template"] = landscape
      document["orientations"]["portrait"]["template"] = portrait
      layout.document = document
      layout.save!
      KioskPublication.publish!(site_tenant.reload, author: nil)
    end
  end

  def variant_eventually(expected)
    deadline = Time.current + 10
    variant = nil
    loop do
      variant = find("img[data-testid='logo']:not(.kiosk-logo--pending)")["data-logo-variant"]
      break if variant == expected || Time.current > deadline

      sleep 0.2
    end
    variant
  end

  it "tablette : rechoisit le logo quand le gabarit change sans rechargement (centré → empilé)" do
    attach_logo(:logo_alt, "#111111")
    publish_by_orientation(landscape: "centered", portrait: "stack")
    page.current_window.resize_to(1024, 768)
    activate_kiosk(create(:kiosk, site: site))
    visit "/kiosk"
    expect(logo_variant).to eq("alt") # centré : fond clair → logo foncé
    page.current_window.resize_to(768, 1024) # empilé : bandeau de marque foncé, même page
    expect(page).to have_css(".kiosk-screen[data-template='stack']")
    expect(variant_eventually("main")).to eq("main")
  end

  it "jumeau du Studio : rechoisit le logo à chaque gabarit choisi, sans rechargement" do
    attach_logo(:logo_alt, "#111111")
    publish_by_orientation(landscape: "centered", portrait: "stack")
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    # Assemblage V2 : le Studio s'ouvre sur « Parcours » (E6, premier de TAB_ORDER) ; l'onglet Apparence se choisit.
    within("nav.studio-tabs") { click_button "Apparence" }
    expect(page).to have_css("[data-testid='appearance-tab']")
    frame = find("iframe.tablet-twin__screen", wait: 10)
    within_frame(frame) { expect(variant_eventually("alt")).to eq("alt") }
    find("[data-testid='template-landscape-stack']").click
    within_frame(frame) do
      expect(page).to have_css(".kiosk-screen[data-template='stack']")
      expect(variant_eventually("main")).to eq("main")
    end
    find("[data-testid='template-landscape-centered']").click
    within_frame(frame) do
      expect(page).to have_css(".kiosk-screen[data-template='centered']")
      expect(variant_eventually("alt")).to eq("alt")
    end
  end

  it "sans second logo : le logo blanc reste affiché (jamais de refus) et le Studio avertit sous 3:1" do
    publish_template("centered")
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    expect(page).to have_css("[data-testid='logo-contrast']", text: "Le logo se voit mal sur le fond de sa zone", wait: 15)
    expect(page).to have_css("[data-testid='logo-contrast']", text: "Ajoutez un second logo")
    within_frame(find("iframe.tablet-twin__screen")) { expect(page).to have_css("img[data-testid='logo'][data-logo-variant='main']") }
  end
end
