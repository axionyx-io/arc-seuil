# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §7.5 (ergonomie, ADR-0027 : thème clair et sombre). (ordre d'Axionyx du
# 28/11, lot C ; audit neutre du 26/11) : « Passer en mode sombre » affiché sur un écran déjà sombre ; 7f2cc5d8 le
# corrigeait sans cause reproduite. Toutes les combinaisons sont rejouées dans Chromium : préférence du système (clair,
# sombre) × choix enregistré (aucun, clair, sombre) au premier rendu, puis changements en cours de session (système qui
# bascule, bascule cliquée, choix fait dans un AUTRE onglet). À chaque étape, le libellé de la bascule est comparé au
# thème RÉELLEMENT affiché (luminance du fond de la page), jamais à une variable.
RSpec.describe "Bascule du thème : libellé juste dans toutes les combinaisons (ADR-0027)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  TO_DARK = "Passer en mode sombre" # rubocop:disable RSpec/LeakyConstantDeclaration
  TO_LIGHT = "Passer en mode clair" # rubocop:disable RSpec/LeakyConstantDeclaration

  def scheme(pw_page, value) = pw_page.emulate_media(colorScheme: value)

  # Thème affiché (fond de la page) et libellé de la bascule, lus dans la page.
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

  def expect_consistent(pw_page, context)
    pw_page.wait_for_timeout(150)
    current = state(pw_page)
    expected = current["shown"] == "dark" ? TO_LIGHT : TO_DARK
    expect(current["label"]).to eq(expected), "#{context} : écran #{current['shown']}, libellé « #{current['label']} »"
    current["shown"]
  end

  def open_app(pw_page)
    pw_page.goto("#{Capybara.app_host || page.server_url}/app")
    pw_page.wait_for_selector("[data-testid='theme-toggle']")
  end

  it "premier rendu : préférence du système × choix enregistré (6 combinaisons)" do
    sign_in_through_ui("b.keller")
    page.driver.with_playwright_page do |pw|
      shown = {}
      %w[light dark].product([ nil, "light", "dark" ]).each do |system, stored|
        scheme(pw, system)
        pw.evaluate(stored ? "localStorage.setItem('seuil.theme', '#{stored}')" : "localStorage.removeItem('seuil.theme')")
        open_app(pw)
        shown[[ system, stored ]] = expect_consistent(pw, "système #{system}, choix #{stored || 'aucun'}")
      end
      expect(shown).to eq([ "light", nil ] => "light", [ "light", "light" ] => "light", [ "light", "dark" ] => "dark",
                          [ "dark", nil ] => "dark", [ "dark", "light" ] => "light", [ "dark", "dark" ] => "dark")
    end
  end

  it "en cours de session : le système bascule, la bascule est cliquée" do
    sign_in_through_ui("b.keller")
    page.driver.with_playwright_page do |pw|
      pw.evaluate("localStorage.removeItem('seuil.theme')")
      scheme(pw, "light")
      open_app(pw)
      expect(expect_consistent(pw, "aucun choix, système clair")).to eq("light")
      scheme(pw, "dark")
      expect(expect_consistent(pw, "aucun choix, le système passe au sombre")).to eq("dark")
      pw.click("[data-testid='theme-toggle']")
      expect(expect_consistent(pw, "bascule cliquée sur un écran sombre")).to eq("light")
      scheme(pw, "light")
      scheme(pw, "dark")
      expect(expect_consistent(pw, "choix clair retenu, le système repasse au sombre")).to eq("light")
      pw.click("[data-testid='theme-toggle']")
      expect(expect_consistent(pw, "bascule cliquée sur un écran clair")).to eq("dark")
    end
  end

  it "choix fait dans un autre onglet : cet onglet suit, et son libellé reste juste quand le système bascule" do
    sign_in_through_ui("b.keller")
    page.driver.with_playwright_page do |pw|
      pw.evaluate("localStorage.removeItem('seuil.theme')")
      scheme(pw, "light")
      open_app(pw)
      other = pw.context.new_page
      other.emulate_media(colorScheme: "light")
      open_app(other)
      other.click("[data-testid='theme-toggle']") # autre onglet : choix « sombre » enregistré
      expect(expect_consistent(other, "autre onglet après la bascule")).to eq("dark")
      expect(expect_consistent(pw, "cet onglet, après le choix de l'autre")).to eq("dark")
      scheme(pw, "dark")
      scheme(pw, "light")
      expect(expect_consistent(pw, "cet onglet, système qui bascule après le choix de l'autre")).to eq("dark")
      other.close
    end
  end
end
