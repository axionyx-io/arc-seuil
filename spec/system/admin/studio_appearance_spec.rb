# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 E1/E2/E3 et F : l'onglet Apparence choisit le gabarit par
# orientation ; la tablette simulée le montre aussitôt (brouillon), la tablette réelle seulement après « Publier » ; pour
# chaque gabarit, en 1024×768 et 768×1024, tablette réelle = jumeau du Studio (même gabarit, mêmes zones, mêmes blocs,
# mêmes positions au pixel près, même couleur). V2-18 E1 (enregistrer n'est pas publier).
RSpec.describe "Studio : onglet Apparence et gabarits, tablette = jumeau (V2-17 F)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    with_tenant(acme) { KioskPublication.publish!(site_tenant, author: nil) } # n°1 : gabarits d'origine
  end

  # Géométrie et contenu de l'accueil rendu : gabarit, zones (position, taille), blocs dans l'ordre, couleur.
  def snapshot_js = <<~JS
    (() => { const s = document.querySelector('.kiosk-screen'); if (!s) return null;
      const r = (e) => { const b = e.getBoundingClientRect(); return [b.x, b.y, b.width, b.height].map(Math.round); };
      return { template: s.dataset.template || null, primary: getComputedStyle(s).getPropertyValue('--primary').trim(),
        zones: [...s.querySelectorAll('.kiosk-zone')].map((z) => ({ zone: z.dataset.zone, rect: r(z),
          blocks: [...z.querySelectorAll(':scope > .kiosk-block')].map((b) => [b.dataset.block, r(b)]) })) }; })()
  JS

  def twin_snapshot
    frame = find("iframe.tablet-twin__screen", wait: 10)
    within_frame(frame) do
      expect(page).to have_css("#kiosk .kiosk-screen", wait: 10)
      page.evaluate_script(snapshot_js)
    end
  end

  def twin_template_eventually(template)
    deadline = Time.current + 10
    snap = nil
    loop do
      snap = begin
        twin_snapshot
      rescue Playwright::Error, Capybara::ElementNotFound
        nil
      end
      break if snap&.dig("template") == template || Time.current > deadline

      sleep 0.2
    end
    snap
  end

  def tablet_snapshot(width, height, capture: nil)
    using_session(:tablet) do
      page.current_window.resize_to(width, height)
      activate_kiosk(create(:kiosk, site: site))
      visit "/kiosk"
      expect(page).to have_css(".kiosk-screen--layout")
      page.save_screenshot(captures.join("#{capture}-tablette.png").to_s) if capture
      page.evaluate_script(snapshot_js)
    end
  end

  # Captures côte à côte pour le contrôle : <gabarit>-<orientation>-jumeau.png (l'iPad du Studio) et
  # <gabarit>-<orientation>-tablette.png (la vraie tablette, même taille d'écran).
  def captures = Rails.root.join("tmp/recette/captures/v2-lot4/F/jumeau").tap { |dir| FileUtils.mkdir_p(dir) }

  def capture_twin(name)
    page.driver.with_playwright_page do |pw|
      pw.locator(".tablet-twin__device").screenshot(path: captures.join("#{name}-jumeau.png").to_s)
    end
  end

  def open_appearance
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    # Assemblage V2 : le Studio s'ouvre sur « Parcours » (E6, premier de TAB_ORDER) ; l'onglet Apparence se choisit.
    within("nav.studio-tabs") { click_button "Apparence" }
    expect(page).to have_css("[data-testid='appearance-tab']")
  end

  it "montre le gabarit choisi dans le jumeau aussitôt, la tablette réelle seulement après « Publier »" do
    open_appearance
    find("[data-testid='template-landscape-stack']").click
    expect(twin_template_eventually("stack")&.dig("template")).to eq("stack")
    click_button "Enregistrer"
    expect(page).to have_content("Brouillon enregistré")
    expect(tablet_snapshot(1024, 768)["template"]).to eq("split") # enregistré, pas publié
    expect(page).to have_css("[data-testid='draft-status']", text: "Brouillon modifié — non publié")
  end

  { landscape: [ 1024, 768 ], portrait: [ 768, 1024 ] }.each do |orientation, (width, height)|
    %w[split stack centered full_bleed].each do |template|
      it "« #{template} » en #{width}×#{height} : tablette réelle = jumeau du Studio (zones, blocs, positions, couleur)" do
        open_appearance
        click_button "Portrait" if orientation == :portrait
        radio = find("[data-testid='template-#{orientation}-#{template}']")
        if radio.checked? # gabarit d'origine : rien à enregistrer, « Enregistrer » reste inactif
          expect(page).to have_button("Enregistrer", disabled: true)
        else
          radio.click
          click_button "Enregistrer"
          expect(page).to have_content("Brouillon enregistré")
        end
        with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) }
        twin = twin_template_eventually(template)
        capture_twin("#{template}-#{orientation}")
        tablet = tablet_snapshot(width, height, capture: "#{template}-#{orientation}")
        expect(tablet["template"]).to eq(template)
        expect(twin).to eq(tablet)
      end
    end
  end
end
