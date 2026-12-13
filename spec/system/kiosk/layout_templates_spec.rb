# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 F : la tablette rend gabarits, zones et blocs de la mise en
# page PUBLIÉE, en paysage 1024×768 et en portrait 768×1024 ; les blocs obligatoires (actions, langue, confidentialité)
# restent visibles et utilisables, rien ne dépasse de l'écran ; sans mise en page publiée, l'accueil d'avant.
# Captures : tmp/recette/captures/v2-lot4/F/<gabarit>-<orientation>.png (comparées à la maquette coquille 4659ccb2).
RSpec.describe "Kiosque : gabarits et zones de l'accueil (V2-17 F)", type: :system do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }

  captures = Rails.root.join("tmp/recette/captures/v2-lot4/F")

  before { with_tenant(acme) { VisitorType.install_defaults! } }

  # Document de départ (tiré du thème, zones de la maquette) avec le gabarit demandé dans les deux orientations : les 4
  # gabarits ont les mêmes zones, seul le rendu change.
  def layout_with(template)
    document = KioskLayoutDocument.from_theme(site_tenant).deep_dup
    document["orientations"].each_value { |layout| layout["template"] = template }
    document
  end

  def publish_template(template)
    with_tenant(acme) do
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = layout_with(template) }.save!
      KioskPublication.publish!(site_tenant.reload, author: nil)
    end
  end

  # band = hauteur du bandeau (Empilé ; Colonne + carte en portrait) ; card = largeur de la carte d'actions.
  def mockup_sizes
    { "stack" => { landscape: { band: 253, card: 966 }, portrait: { band: 257, card: 710 } },
      "split" => { portrait: { band: 277, card: 710 } },
      "full_bleed" => { portrait: { card: 710 } } }
  end

  # Dimensions de la maquette (VERDICT_F_2, mesurées par Axionyx sur 4659ccb2), à ±5 %.
  def expect_mockup_sizes(template, orientation, captures)
    target = mockup_sizes.dig(template, orientation)
    return unless target

    sizes = page.evaluate_script(<<~JS)
      ({ band: Math.round(document.querySelector('[data-zone=aside]').getBoundingClientRect().height),
         card: Math.round(document.querySelector('.kiosk-choices').getBoundingClientRect().width) })
    JS
    File.open(captures.join("tailles.txt"), "a") { |f| f.puts("#{template} #{orientation} #{sizes} maquette #{target}") }
    target.each { |key, value| expect(sizes[key.to_s]).to be_within(value * 0.05).of(value), "#{key} : #{sizes[key.to_s]} px, maquette #{value}" }
  end

  def overflowing
    page.evaluate_script(<<~JS)
      (() => { const r = document.querySelector('.kiosk-screen').getBoundingClientRect();
        return [...document.querySelectorAll('.kiosk-screen *')].filter((e) => {
          const b = e.getBoundingClientRect(); return b.width && (b.right > window.innerWidth + 1 || b.left < -1); }).length
          + (document.documentElement.scrollWidth > window.innerWidth ? 1 : 0); })()
    JS
  end

  # Contrôles du visiteur (boutons, langues, confidentialité) entièrement visibles sans défiler, ni rognés par leur zone.
  def hidden_controls
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll('.kiosk-screen button')].filter((e) => {
        const b = e.getBoundingClientRect(); const z = e.closest('.kiosk-zone').getBoundingClientRect();
        return b.top < Math.max(0, z.top) - 1 || b.bottom > Math.min(window.innerHeight, z.bottom) + 1; }).map((e) => e.textContent.trim())
    JS
  end

  %w[split stack centered full_bleed].each do |template|
    { landscape: [ 1024, 768 ], portrait: [ 768, 1024 ] }.each do |orientation, (width, height)|
      it "rend « #{template} » en #{orientation} #{width}×#{height} : zones, obligatoires visibles, rien ne dépasse" do
        publish_template(template)
        page.current_window.resize_to(width, height)
        activate_kiosk(create(:kiosk, site: site))
        expect(page).to have_css(".kiosk-screen--layout[data-template='#{template}']")
        expect(page).to have_css("[data-zone='aside']", count: 1)
        expect(page).to have_button("J'ai un rendez-vous").and have_button("Je quitte le bâtiment")
        expect(page).to have_css("nav.lang").and have_button("Confidentialité")
        expect(overflowing).to eq(0)
        visit "/kiosk" # sans le bandeau « Tablette activée » : l'écran tel qu'au repos
        expect(page).to have_css(".kiosk-screen--layout[data-template='#{template}']").and have_no_css(".flash")
        expect(hidden_controls).to eq([])
        FileUtils.mkdir_p(captures)
        page.save_screenshot(captures.join("#{template}-#{orientation}.png").to_s)
      end
    end
  end

  # Contrôle côte à côte avec la maquette : avec un logo et le texte d'accueil de la maquette,
  # en FR clair, DE sombre et EN clair, pour chaque gabarit et chaque orientation.
  %w[split stack centered full_bleed].each do |template|
    { landscape: [ 1024, 768 ], portrait: [ 768, 1024 ] }.each do |orientation, (width, height)|
      it "« #{template} » en #{orientation} avec logo, FR clair, DE sombre, EN clair : obligatoires visibles, rien ne dépasse" do
        site_tenant.update_settings!(texts: { "welcome" => { "fr" => "Bienvenue chez Acme SA", "de" => "Herzlich willkommen bei der Acme SA",
                                                             "en" => "Welcome to Acme SA" } })
        site_tenant.logo.attach(io: StringIO.new(<<~SVG), filename: "logo.svg", content_type: "image/svg+xml")
          <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 220 64"><text x="0" y="52" font-family="Arial" font-weight="800" font-size="60" fill="#ffffff">ACME</text></svg>
        SVG
        publish_template(template)
        page.current_window.resize_to(width, height)
        activate_kiosk(create(:kiosk, site: site))
        visit "/kiosk"
        expect(page).to have_css("img[data-testid='logo']").and have_css("[data-testid='welcome']", text: "Bienvenue chez Acme SA")
        FileUtils.mkdir_p(captures)
        [ [ nil, "light", "fr" ], [ "Deutsch", "dark", "de" ], [ "English", "light", "en" ] ].each do |language, scheme, locale|
          click_button language if language
          page.driver.with_playwright_page { |pw| pw.emulate_media(colorScheme: scheme) }
          expect(page).to have_css("html[lang='#{locale}'], [data-testid='welcome']")
          expect(overflowing).to eq(0)
          expect(hidden_controls).to eq([])
          page.save_screenshot(captures.join("logo-#{template}-#{orientation}-#{locale}-#{scheme}.png").to_s)
        end
        expect_mockup_sizes(template, orientation, captures)
      end
    end
  end

  it "sans mise en page publiée (bascule « telle qu'avant ») : l'accueil d'avant, sans zones" do
    KioskPublication.publish_initial!(site_tenant)
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css(".kiosk-screen__header").and have_no_css(".kiosk-screen--layout")
  end

  # Geste F a68c09ef (relecture2 07/12 20h29, F-2) : une mise en page enregistrée AVANT F (zones de départ de G : tout en
  # zone principale en portrait) est rendue avec les zones de F, sur la tablette comme dans le jumeau : Empilé a son
  # bandeau, Plein écran paysage ne masque plus les langues.
  def legacy_document(template)
    document = layout_with(template)
    document["blocks"].each { |b| b["props"] = b["props"].merge("align" => "start") if b["props"].key?("align") }
    # Comme « Annexe essai 2 » sur la pile du geste : tout en zone principale dans les deux orientations.
    document["orientations"].each_value { |layout| layout["zones"] = KioskLayoutDocument::LEGACY_ZONINGS.first.deep_dup }
    document
  end

  { "full_bleed" => [ 1024, 768 ], "stack" => [ 768, 1024 ] }.each do |template, (width, height)|
    it "mise en page d'avant F, « #{template} » #{width}×#{height} : zones de F, langues visibles, rien ne dépasse" do
      with_tenant(acme) do
        KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = legacy_document(template) }.save!
        KioskPublication.publish!(site_tenant.reload, author: nil)
      end
      page.current_window.resize_to(width, height)
      activate_kiosk(create(:kiosk, site: site))
      visit "/kiosk"
      expect(page).to have_css(".kiosk-screen[data-template='#{template}']")
      expect(page).to have_css("[data-zone='aside'] [data-block='language']")
      expect(page).to have_css("[data-zone='aside'] [data-block='logo']")
      expect(page).to have_css("[data-zone='footer'] [data-block='privacy_link']")
      expect(overflowing).to eq(0)
      expect(hidden_controls).to eq([])
      page.save_screenshot(captures.join("avant-F-#{template}-#{width}x#{height}.png").to_s)
    end
  end
end
