# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-01, STA-02, CDC §7.5 (WCAG 1.4.10). Contrôle final d'Axionyx du 29/11 (00h57, capture P9) :
# en allemand à 390 px, « Voranmeldungsquote » sortait de sa tuile (texte 218→373 px, tuile 201→357). La césure
# automatique (hyphens: auto) dépend d'un dictionnaire allemand dans le NAVIGATEUR : le Chromium de Playwright en
# embarque un (hyphen-data), pas WebKit (moteur de Safari), et rien ne le garantit sur un iPad. La spec d'avant mesurait
# scrollWidth dans ce Chromium-là : verte. Celle-ci retire la césure automatique (hyphens: manual, comme un navigateur
# sans dictionnaire ; les traits d'union conditionnels U+00AD restent) et mesure la BOÎTE DU TEXTE (Range sur chaque
# nœud de texte) contre la boîte de sa tuile, ou du contenu de la page pour les titres : Statistiques et accueil, FR,
# DE et EN, à 360, 390 et 414 px.
RSpec.describe "Textes dans leur boîte sans césure automatique", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Siège", tenants: [ acme ])
    map_groups!(acme)
  end

  NO_AUTO_HYPHENS = "*, *::before, *::after { -webkit-hyphens: manual !important; hyphens: manual !important; }" # rubocop:disable RSpec/LeakyConstantDeclaration,Lint/ConstantDefinitionInBlock

  def escaping_texts
    # Feuille construite (CSSOM) : la CSP de la page refuse toute balise <style> injectée.
    page.execute_script("const s = new CSSStyleSheet(); s.replaceSync(arguments[0]); document.adoptedStyleSheets = [...document.adoptedStyleSheets, s];", NO_AUTO_HYPHENS)
    page.evaluate_script(<<~JS)
      (() => {
        const out = [];
        const nodes = document.querySelectorAll(".tile strong, .tile span, main h1, main h2, main h3");
        nodes.forEach((el) => {
          const box = (el.closest(".tile") || el.closest("main")).getBoundingClientRect();
          const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
          for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            if (!node.textContent.trim()) continue;
            const range = document.createRange();
            range.selectNodeContents(node);
            const text = range.getBoundingClientRect();
            if (text.width && (text.left < box.left - 1 || text.right > box.right + 1)) {
              out.push(`${node.textContent.trim()} : texte ${Math.round(text.left)}→${Math.round(text.right)}, boîte ${Math.round(box.left)}→${Math.round(box.right)}`);
            }
          }
        });
        return out;
      })()
    JS
  end

  it "garde chaque texte de tuile et chaque titre dans sa boîte, sans césure automatique, en FR, DE et EN à 360, 390 et 414 px" do
    sign_in_through_ui("b.keller")
    results = %w[de fr en].product([ 360, 390, 414 ], %w[statistics home]).to_h do |locale, width, screen|
      page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: 844 }) }
      visit "/app?locale=#{locale}#/#{screen == 'home' ? '' : screen}"
      expect(page).to have_css(screen == "home" ? "main h1" : "[data-testid='stat-tiles'] .tile", minimum: 1)
      [ "#{locale} #{width} #{screen}", escaping_texts ]
    end
    expect(results.values).to all(be_empty), results.reject { |_, list| list.empty? }.inspect
    page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: 1440, height: 900 }) }
  end
end
