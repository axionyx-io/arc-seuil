# frozen_string_literal: true

# Exigences couvertes : CDC §7.5 (WCAG 2.1 AA 2.1.1 clavier, 2.4.3 ordre), V2 point 15 (éditeur type Word), contrôle de la
# maquette du lot 3 (M8 : 53 tabulations pour atteindre le texte). Le ruban est UN arrêt Tab (WAI-ARIA « toolbar ») ;
# les flèches, Début et Fin atteignent chacune de ses commandes ; Tab suivant entre dans le texte.
require "rails_helper"

RSpec.describe "Éditeur riche au clavier : ruban en barre d'outils (V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "le ruban ne prend qu'une tabulation, et les flèches parcourent toutes ses commandes" do # rubocop:disable RSpec/ExampleLength -- parcours clavier entier du ruban puis des langues
    driven_by :ipad_landscape
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/new"
    ribbon = find("[role=toolbar]", match: :first)
    tabbable = page.evaluate_script(<<~JS)
      [...document.querySelector('[role=toolbar]').querySelectorAll('button, select')]
        .filter((el) => !el.disabled && el.getClientRects().length && el.tabIndex === 0).length
    JS
    expect(tabbable).to eq(1)

    items = page.evaluate_script(<<~JS)
      [...document.querySelector('[role=toolbar]').querySelectorAll('button:not([disabled]), select:not([disabled])')]
        .filter((el) => el.getClientRects().length && !el.closest('.rt-popover')).map((el) => el.getAttribute('aria-label') || el.title)
    JS
    expect(items.size).to be >= 15
    ribbon.find("[tabindex='0']").send_keys(:home)
    visited = items.size.times.map do
      label = page.evaluate_script("document.activeElement.getAttribute('aria-label') || document.activeElement.title")
      page.driver.with_playwright_page { |pw| pw.keyboard.press("ArrowRight") }
      label
    end
    expect(visited).to eq(items)
    expect(page.evaluate_script("document.activeElement.getAttribute('aria-label') || document.activeElement.title")).to eq(items.first) # boucle

    page.driver.with_playwright_page { |pw| pw.keyboard.press("End") }
    expect(page.evaluate_script("document.activeElement.getAttribute('aria-label') || document.activeElement.title")).to eq(items.last)
    page.driver.with_playwright_page { |pw| pw.keyboard.press("Tab") }
    expect(page.evaluate_script("document.activeElement.classList.contains('ProseMirror')")).to be(true)

    # Onglets de langue (tablist) : un arrêt, flèches entre FR, DE, EN.
    find("[role=tablist] [role=tab][aria-selected=true]", match: :first).send_keys(:right)
    expect(page.evaluate_script("document.activeElement.textContent")).to start_with("DE")
    page.driver.with_playwright_page { |pw| pw.keyboard.press("ArrowRight") }
    expect(page.evaluate_script("document.activeElement.textContent")).to start_with("EN")
  end
end
