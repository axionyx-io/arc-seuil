# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : V2-4 (Axionyx 02/12 : civilité Madame/Monsieur), ADM-04 (carnet d'adresses), §7.5 (tableaux tenus dans
# leur carte). Le carnet montre la civilité de chaque contact sur sa propre ligne, au-dessus du nom, dans la langue de
# l'écran ; la colonne « Nom » ne s'élargit pas : en allemand à 1024 px, le tableau ne dépasse pas sa carte (défaut trouvé
# par la CI du 03/12 avec « Frau Lise Meitner » sur une ligne).
RSpec.describe "Carnet : civilité au-dessus du nom (V2-4)", type: :system do
  before { Seuil::Seeds::Demo.new.run }

  it "affiche « Frau » sur sa ligne et garde le tableau dans sa carte en allemand à 1024 px" do
    sign_in_through_ui("b.keller")
    visit "/app"
    find("[data-testid='language-select']").select("DE")
    expect(page).to have_css("html[lang='de']", wait: 10)
    page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 1024, height: 768) }
    visit "about:blank"
    visit "/app#/visitors"
    row = find("main table.table tbody tr", text: "Lise Meitner")
    expect(row).to have_css("[data-testid='visitor-salutation']", exact_text: "Frau")
    fits = page.evaluate_script(<<~JS)
      (() => { const t = document.querySelector("main table.table");
        return t.getBoundingClientRect().right <= t.closest(".panel").getBoundingClientRect().right + 1; })()
    JS
    expect(fits).to be(true)
  end
end
