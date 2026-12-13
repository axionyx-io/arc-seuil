# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-01, KIO-02, §7.5 (refonte visuelle du 27/11, point 24 : sur la démo, les messages du kiosque
# « Code invalide ou expiré. » et « Tablette … activée. » étaient posés tout en haut, SOUS le bandeau DÉMONSTRATION
# collant, et donc presque invisibles). Le message est entièrement visible, sous le bandeau, en mode démo comme hors démo.
RSpec.describe "Kiosque : le message du serveur reste visible sous le bandeau de démonstration", type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:kiosk) { create(:kiosk, site: create(:site, name: "Siège", tenants: [ acme ]), name: "Tablette siège") }

  def boxes
    page.evaluate_script(<<~JS)
      (() => {
        const r = (el) => el && el.getBoundingClientRect();
        const banner = r(document.querySelector(".seuil-demo-banner"));
        const flash = r(document.querySelector("body > .flash"));
        return { banner_bottom: banner ? banner.bottom : 0, flash_top: flash ? flash.top : null, flash_height: flash ? flash.height : 0,
                 hidden: (() => { const f = document.querySelector("body > .flash"); if (!f) return true;
                   const b = f.getBoundingClientRect(); const at = document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2);
                   return !(at === f || f.contains(at)); })() };
      })()
    JS
  end

  # Scénario final du 28/11 sur la démo : « Tablette … activée. » sur fond TRANSLUCIDE par-dessus le logo de l'entité
  # (texte sombre sur barres blanches). Le fond du message est opaque : rien de ce qui est dessous ne transparaît.
  def opaque?
    page.evaluate_script(<<~JS)
      (() => { const s = getComputedStyle(document.querySelector("body > .flash"));
        const alpha = (c) => { const m = c.match(/rgba?\(([^)]+)\)/); if (!m) return 1; const p = m[1].split(","); return p.length > 3 ? parseFloat(p[3]) : 1; };
        return alpha(s.backgroundColor) === 1; })()
    JS
  end

  [ true, false ].each do |demo|
    it "code faux puis activation : chaque message est visible (démo : #{demo})" do
      allow(Seuil::Demo).to receive(:enabled?).and_return(demo)
      code = kiosk.issue_activation_code!
      visit "/kiosk"
      fill_in "code", with: "ZZZZZZZZ"
      click_button "Activer"
      expect(page).to have_css("body > .flash", text: "Code invalide ou expiré")
      b = boxes
      expect([ b["flash_top"] >= b["banner_bottom"], b["hidden"], opaque? ]).to eq([ true, false, true ])

      fill_in "code", with: code
      click_button "Activer"
      expect(page).to have_css("body > .flash", text: "activée")
      b = boxes
      expect([ b["flash_top"] >= b["banner_bottom"], b["hidden"], opaque? ]).to eq([ true, false, true ])
    end
  end

  # Décision d'Axionyx (28/11 07h54) : le message est posé SOUS le bandeau et AU-DESSUS de l'en-tête de l'entité, jamais
  # par-dessus le logo ; fond plein ; à 1024×768, 768×1024 et 390×844.
  [ [ 1024, 768 ], [ 768, 1024 ], [ 390, 844 ] ].each do |width, height|
    it "activation à #{width}×#{height} : message opaque entre le bandeau et l'en-tête, jamais sur le logo" do
      allow(Seuil::Demo).to receive(:enabled?).and_return(true)
      code = kiosk.issue_activation_code!
      page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: width, height: height) }
      visit "/kiosk"
      fill_in "code", with: code
      click_button "Activer"
      expect(page).to have_css("body > .flash", text: "activée")
      expect(page).to have_css("#kiosk [data-testid=kiosk-screen]")
      layout = page.evaluate_script(<<~JS)
        (() => { const r = (s) => document.querySelector(s).getBoundingClientRect();
          return { banner: r(".seuil-demo-banner").bottom, flash_top: r("body > .flash").top, flash_bottom: r("body > .flash").bottom,
                   app_top: r("#kiosk").top, flash_right: r("body > .flash").right }; })()
      JS
      expect(layout["flash_top"]).to be >= layout["banner"] - 0.5
      expect(layout["flash_bottom"]).to be <= layout["app_top"] + 0.5 # au-dessus de l'en-tête : jamais sur le logo
      expect(layout["flash_right"]).to be <= width + 0.5 # pas de débordement horizontal
      expect(opaque?).to be(true)
    end
  end
end
