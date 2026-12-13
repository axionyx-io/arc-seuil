# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : §7.5-a, §7.5-f (audit neutre du 26/11, téléphone 390 px : boutons de 38 px de haut, liens d'heure
# et liens des listes de 19 px, « Télécharger le modèle » de 24 px, flèches de 20 px). Au téléphone, chaque bouton,
# lien de liste, liste déroulante et champ du back-office fait au moins 44 px de haut ; seuls les liens au fil d'une
# phrase (texte courant) sont exclus, comme le permet WCAG 2.5.8. Champ fichier (FileInput) : la
# cible est le bouton peint, pas le champ natif masqué.
RSpec.describe "Back-office au téléphone : cibles tactiles d'au moins 44 px", type: :system do
  before { Seuil::Seeds::Demo.new.run }

  let(:small_targets_js) do
    <<~JS
    Array.from(document.querySelectorAll("main a, main button, main select, main input:not([type=checkbox]):not([type=radio]):not([type=hidden]), main summary, main .file-input__button"))
      .filter((el) => el.offsetParent !== null && !el.closest("p, li.plain-text") && !el.matches(".file-input__native"))
      .map((el) => [el.tagName, (el.textContent || el.getAttribute("aria-label") || el.name || "").trim().slice(0, 30), Math.round(el.getBoundingClientRect().height)])
      .filter(([, , h]) => h > 0 && h < 44)
    JS
  end

  it "ne laisse aucune cible tactile de moins de 44 px sur les vues du back-office" do
    driven_by :mobile
    sign_in_through_ui("b.keller")
    small = BackOfficeViews::ALL.to_h do |route|
      visit "/app#{route == '/' ? '' : "##{route}"}"
      expect(page).to have_css("main", wait: 15)
      page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
      [ route, page.evaluate_script(small_targets_js) ]
    end
    expect(small.reject { |_, list| list.empty? }).to eq({})
  end
end
