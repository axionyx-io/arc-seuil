# frozen_string_literal: true

require "rails_helper"
require "chunky_png"

# Exigences couvertes : V2-17 F, DECISIONS Axionyx 03h36 (« la langue active à la couleur » dans les 4 gabarits) ;
# mineurs du geste F a68c09ef, portés dans la base+1 sur ordre d'Axionyx (22h41) :
#   1. Centré : la langue active était noire (couleur du titre), pas à la couleur de l'entité ;
#   2. Colonne + carte en paysage : « English » passait seul à la ligne sous « Français » et « Deutsch » ;
#   3. avec une image de fond, le pied (nom du site, confidentialité) était posé sans fond sur l'image, peu lisible.
RSpec.describe "Kiosque : mineurs de rendu des gabarits (geste F, base+1)", type: :system do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before { with_tenant(acme) { VisitorType.install_defaults! } }

  def publish_template(template)
    with_tenant(acme) do
      document = KioskLayoutDocument.from_theme(site_tenant).deep_dup
      document["orientations"].each_value { |layout| layout["template"] = template }
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = document }.save!
      KioskPublication.publish!(site_tenant.reload, author: nil)
    end
  end

  def open_kiosk(template, width, height)
    publish_template(template)
    page.current_window.resize_to(width, height)
    activate_kiosk(create(:kiosk, site: site))
    visit "/kiosk"
    expect(page).to have_css(".kiosk-screen--layout[data-template='#{template}']")
  end

  [ [ "light", [ 1024, 768 ] ], [ "dark", [ 1024, 768 ] ], [ "light", [ 768, 1024 ] ] ].each do |scheme, (width, height)|
    it "Centré #{width}×#{height} #{scheme} : la langue active a la couleur de l'entité (celle du 1er choix), jamais celle du titre" do
      open_kiosk("centered", width, height)
      page.driver.with_playwright_page { |pw| pw.emulate_media(colorScheme: scheme) }
      colors = page.evaluate_script(<<~JS)
        (() => { const s = (q) => getComputedStyle(document.querySelector(q));
          return { lang: s('.lang__button--active').backgroundColor, first: s('.kiosk-choices > button.kiosk-choice').backgroundColor,
                   title: s('[data-testid=welcome]').color }; })()
      JS
      expect(colors["lang"]).to eq(colors["first"])
      expect(colors["lang"]).not_to eq(colors["title"])
    end
  end

  %w[fr de en].each do |locale|
    it "Colonne + carte 1024×768 (#{locale}) : les trois langues sur une seule ligne, cibles ≥ 44 px" do
      open_kiosk("split", 1024, 768)
      click_button({ "de" => "Deutsch", "en" => "English" }[locale]) unless locale == "fr"
      expect(page).to have_css("html[lang='#{locale}'], .lang__button--active[lang='#{locale}']")
      boxes = page.evaluate_script(<<~JS)
        [...document.querySelectorAll('[data-zone=aside] .lang__button')].map((b) => { const r = b.getBoundingClientRect();
          return { top: Math.round(r.top), height: r.height, width: r.width, text: b.textContent.trim() }; })
      JS
      expect(boxes.size).to eq(3)
      expect(boxes.map { |b| b["top"] }.uniq.size).to eq(1), boxes.inspect
      expect(boxes).to all(satisfy { |b| b["height"] >= 44 && b["width"] >= 44 })
    end
  end

  # Image de fond sombre : le texte du pied doit se lire sur son propre fond (≥ 4,5:1), quel que soit le gabarit.
  def attach_dark_background
    png = ChunkyPNG::Image.new(64, 64, ChunkyPNG::Color.rgb(20, 20, 20))
    site_tenant.background.attach(io: StringIO.new(png.to_blob), filename: "fond.png", content_type: "image/png")
  end

  def footer_contrasts
    page.evaluate_script(<<~JS)
      (() => {
        const rgb = (c) => (c.match(/[\\d.]+/g) || []).map(Number);
        const lum = ([r, g, b]) => { const f = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
          return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b); };
        const backing = (el) => { for (let e = el; e; e = e.parentElement) {
            const s = getComputedStyle(e); if (s.backgroundImage !== 'none') return null; // texte posé sur l'image
            const c = rgb(s.backgroundColor); if (c.length >= 3 && (c.length < 4 || c[3] >= 0.99)) return c; }
          return null; };
        return [...document.querySelectorAll('[data-zone=footer] :is(.kiosk-site, .kiosk-privacy__toggle)')].map((el) => {
          const bg = backing(el); const fg = rgb(getComputedStyle(el).color);
          if (!bg) return { text: el.textContent.trim(), ratio: 0 };
          const [a, b] = [lum(fg), lum(bg)].sort((x, y) => y - x);
          return { text: el.textContent.trim(), ratio: Math.round(((a + 0.05) / (b + 0.05)) * 100) / 100 }; });
      })()
    JS
  end

  %w[split stack centered full_bleed].each do |template|
    { landscape: [ 1024, 768 ], portrait: [ 768, 1024 ] }.each do |orientation, (width, height)|
      it "avec image de fond, « #{template} » en #{orientation} : le pied se lit sur son propre fond (≥ 4,5:1)" do
        attach_dark_background
        open_kiosk(template, width, height)
        expect(page).to have_css(".kiosk-screen--background")
        contrasts = footer_contrasts
        expect(contrasts).not_to be_empty
        expect(contrasts).to all(satisfy { |c| c["ratio"] >= 4.5 }), contrasts.inspect
      end
    end
  end
end
