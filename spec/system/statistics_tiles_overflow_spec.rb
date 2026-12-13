# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-01, STA-02, CDC §7.5 (WCAG 1.4.10, recomposition). Contrôle d'Axionyx du 28/11 (21h21) : en
# allemand à 390 px, « Voranmeldungsquote » et « Unterschriftsquote der Regelung » débordaient de leur tuile. Césure
# automatique (hyphens, langue posée sur <html>) sur toutes les tuiles ; aucune tuile ne déborde, libellé ni valeur,
# en DE, FR et EN, à 360 et 390 px.
RSpec.describe "Statistiques : tuiles sans débordement sur téléphone", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Siège", tenants: [ acme ])
    map_groups!(acme)
  end

  def overflowing
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".tile strong, .tile span")]
        .filter((el) => el.scrollWidth > el.clientWidth + 1 || el.getBoundingClientRect().right > el.closest(".tile").getBoundingClientRect().right + 1)
        .map((el) => el.textContent.trim())
    JS
  end

  it "aucune tuile ne déborde en DE, FR et EN, à 360 et 390 px ; la langue est posée sur <html>" do
    sign_in_through_ui("b.keller")
    results = %w[de fr en].product([ 360, 390 ]).to_h do |locale, width|
      page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: 844 }) }
      visit "/app?locale=#{locale}#/statistics"
      expect(page).to have_css("[data-testid='stat-tiles'] .tile", minimum: 5)
      expect(page.evaluate_script("document.documentElement.lang")).to eq(locale)
      [ "#{locale} #{width}", overflowing ]
    end
    expect(results.values).to all(be_empty), results.reject { |_, list| list.empty? }.inspect
    page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: 1440, height: 900 }) }
  end
end
