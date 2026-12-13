# frozen_string_literal: true

require "rails_helper"

# Passe Safari, mode sombre (« Passer en mode sombre » sur un écran déjà sombre ; GO d'Axionyx du
# 28/11 12h55, lot C). Dans WebKit, poste de bureau 1280×800 et iPad 768×1024 : préférence du système (clair, sombre) ×
# choix enregistré (aucun, clair, sombre) au premier rendu, puis en cours de session le système qui bascule, la bascule
# touchée, et un choix fait dans un AUTRE onglet. Le libellé de la bascule est comparé au thème RÉELLEMENT affiché
# (luminance du fond de la page), jamais à une variable. Même mesure que spec/system/theme_toggle_spec.rb (Chromium).
# Exigences couvertes : CDC §7.5 (ADR-0027, thème clair et sombre).
RSpec.describe "Passe Safari (WebKit) : bascule du thème juste dans toutes les combinaisons", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:to_dark) { "Passer en mode sombre" }
  let(:to_light) { "Passer en mode clair" }

  before { map_groups!(acme) }

  def state(pw_page)
    pw_page.evaluate(<<~JS)
      (() => {
        const [r, g, b] = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number);
        const shown = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 < 0.5 ? "dark" : "light";
        const label = document.querySelector("[data-testid='theme-toggle']").getAttribute("aria-label");
        return { shown, label };
      })()
    JS
  end

  def consistent(pw_page, context)
    pw_page.wait_for_timeout(150)
    current = state(pw_page)
    expected = current["shown"] == "dark" ? to_light : to_dark
    expect(current["label"]).to eq(expected), "#{context} : écran #{current['shown']}, libellé « #{current['label']} »"
    current["shown"]
  end

  def open_app(pw_page)
    pw_page.goto("#{Capybara.app_host || page.server_url}/app")
    pw_page.wait_for_selector("[data-testid='theme-toggle']")
  end

  def shot(pw_page, name)
    dir = Rails.root.join("tmp/recette/captures")
    FileUtils.mkdir_p(dir)
    pw_page.screenshot(path: dir.join("#{WEBKIT_PASS_ENGINE}-theme-#{name}.png").to_s, scale: "css", caret: "initial")
  end

  { webkit_desktop: "bureau", ipad_webkit_portrait: "ipad" }.each do |driver, device|
    describe device do
      before { driven_by driver }

      it "premier rendu : préférence du système × choix enregistré (6 combinaisons)" do
        sign_in_through_ui("b.keller")
        with_pw do |pw|
          shown = {}
          %w[light dark].product([ nil, "light", "dark" ]).each do |system, stored|
            pw.emulate_media(colorScheme: system)
            pw.evaluate(stored ? "localStorage.setItem('seuil.theme', '#{stored}')" : "localStorage.removeItem('seuil.theme')")
            open_app(pw)
            shot(pw, "#{device}-systeme-#{system}-choix-#{stored || 'aucun'}")
            shown[[ system, stored ]] = consistent(pw, "système #{system}, choix #{stored || 'aucun'}")
          end
          expect(shown).to eq([ "light", nil ] => "light", [ "light", "light" ] => "light", [ "light", "dark" ] => "dark",
                              [ "dark", nil ] => "dark", [ "dark", "light" ] => "light", [ "dark", "dark" ] => "dark")
        end
      end

      it "en cours de session : le système bascule, la bascule est touchée, un autre onglet choisit" do
        sign_in_through_ui("b.keller")
        with_pw do |pw|
          pw.evaluate("localStorage.removeItem('seuil.theme')")
          pw.emulate_media(colorScheme: "light")
          open_app(pw)
          expect(consistent(pw, "aucun choix, système clair")).to eq("light")
          pw.emulate_media(colorScheme: "dark")
          expect(consistent(pw, "aucun choix, le système passe au sombre")).to eq("dark")
          device == "ipad" ? pw.locator("[data-testid='theme-toggle']").tap_point : pw.click("[data-testid='theme-toggle']")
          expect(consistent(pw, "bascule sur un écran sombre")).to eq("light")
          pw.emulate_media(colorScheme: "light")
          pw.emulate_media(colorScheme: "dark")
          expect(consistent(pw, "choix clair retenu, le système repasse au sombre")).to eq("light")

          other = pw.context.new_page
          other.emulate_media(colorScheme: "dark")
          open_app(other)
          expect(consistent(other, "autre onglet, choix clair retenu")).to eq("light")
          other.click("[data-testid='theme-toggle']") # autre onglet : choix « sombre » enregistré
          expect(consistent(other, "autre onglet après la bascule")).to eq("dark")
          expect(consistent(pw, "cet onglet, après le choix de l'autre")).to eq("dark")
          other.close
        end
      end
    end
  end
end
