# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-02, §10.1-07, SECU-02, CDC §7.5.
# (relecture du guide du 29/11, p. 146) : la page 404 statique s'affichait dans la police du
# système (la police de l'application n'y était jamais chargée) et son bouton trilingue « Retour à l'accueil · Zur
# Startseite · Back to home » se coupait sur deux lignes au milieu d'un libellé. Les pages d'erreur statiques prennent la
# police de l'application, auto-hébergée dans public/ (aucun CDN), par une feuille statique (aucun style en ligne, CSP
# stricte des fichiers publics) ; le bouton empile ses libellés, un par langue, chacun sur UNE ligne.
RSpec.describe "Page 404 : police de l'application et bouton trilingue empilé", type: :system do
  # En test, Rails montre sa page de diagnostic ; ici, la page servie en production (public/404.html).
  around do |example|
    config = Rails.application.env_config
    previous = config["action_dispatch.show_detailed_exceptions"]
    config["action_dispatch.show_detailed_exceptions"] = false
    example.run
  ensure
    config["action_dispatch.show_detailed_exceptions"] = previous
  end

  def font_state
    page.driver.with_playwright_page do |pw|
      pw.evaluate(<<~JS)
        async () => { await document.fonts.ready;
          const sheets = Array.from(document.styleSheets).map((s) => s.href).filter(Boolean).map((h) => new URL(h).pathname);
          const loaded = Array.from(document.fonts).filter((f) => f.status === 'loaded').map((f) => `${f.family.replace(/"/g, '')} ${f.weight}`);
          return { sheets, loaded, inline: document.querySelectorAll('style, [style]').length }; }
      JS
    end
  end

  # Libellés du bouton : langue, nombre de lignes occupées, et le bouton tient dans la carte.
  def back_labels
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll('a.seuil-error__back [lang]')).map((el) => {
        const r = document.createRange(); r.selectNodeContents(el);
        const tops = new Set(Array.from(r.getClientRects()).map((b) => Math.round(b.top)));
        return [el.getAttribute('lang'), tops.size]; })
    JS
  end

  [ [ 1280, 800 ], [ 390, 844 ], [ 320, 640 ] ].each do |width, height|
    it "#{width}×#{height} : police Roboto Condensed chargée par la feuille statique, un libellé par ligne et par langue" do
      page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: width, height: height) }
      visit "/une-page-qui-nexiste-pas"
      expect(page).to have_css("body.seuil-error h1", text: "Page introuvable")
      state = font_state
      expect(state["sheets"]).to eq([ "/seuil-error.css" ])
      expect(state["inline"]).to eq(0)
      expect(state["loaded"]).to include("Roboto Condensed 400", "Roboto Condensed 700")
      expect(page.evaluate_script("getComputedStyle(document.body).fontFamily")).to start_with('"Roboto Condensed"')
      expect(back_labels).to eq([ [ "fr", 1 ], [ "de", 1 ], [ "en", 1 ] ])
      expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= width
      FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
      page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/n92-404-#{width}.png").to_s) }
    end
  end

  it "sert la police depuis public/fonts, identique à celle de l'application, autorisée par la CSP des fichiers publics" do
    %w[400 500 700].each do |weight|
      served = Rails.root.join("public/fonts/roboto-condensed-latin-#{weight}-normal.woff2")
      expect(served.binread).to eq(Rails.root.join("app/assets/fonts/roboto-condensed-latin-#{weight}-normal.woff2").binread)
    end
    csp = Seuil::StaticHeaders.csp(Rails.public_path.to_s)
    expect(csp).to include("font-src 'self'", "style-src 'self'")
  end
end
