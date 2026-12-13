# frozen_string_literal: true

require "rails_helper"

# Regeste clavier G du 07/12, M1 et M3, rejoués dans WebKit : au clavier, « Essayer la tablette »
# fait entrer le focus dans la tablette avec un anneau VISIBLE sur la coque (≥ 3:1 des deux côtés, ≥ 2 px, jamais mis à
# l'échelle), à 1440 et 390 px ; les liens d'évitement posent le focus sans quitter le Studio. Firefox (M2) n'est pas
# dans le banc : prouvé par TabletTwin.spec.ts (le Studio lit lui-même l'élément actif) et au regeste.
# Exigences couvertes : V2-17 (jumeau de tablette), WCAG 2.4.1, 2.4.7, 1.4.11.
RSpec.describe "Passe Safari (WebKit) : clavier du jumeau de tablette", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich")
    driven_by :webkit_desktop
    map_groups!(acme)
  end

  [ 1440, 390 ].each do |width|
    it "à #{width} px : anneau visible sur la coque, liens d'évitement sans changer d'écran" do
      page.current_window.resize_to(width, 900)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/studio"
      find("iframe.tablet-twin__screen", wait: 10)
      [ [ "Aller au contenu", "main" ], [ "Aller à la tablette", "studio-twin" ] ].each do |text, target|
        page.execute_script("arguments[0].focus()", find("a.skip", text: text, visible: :all))
        page.send_keys(:enter)
        expect(page).to have_css("[data-testid='open-publish']")
        expect([ page.evaluate_script("location.hash"), page.evaluate_script("document.activeElement.id") ])
          .to eq([ "#/admin/studio", target ])
      end
      find("[data-testid='full-enter']").click
      expect(page.evaluate_script("document.activeElement.dataset.testid")).to eq("full-exit")
      inside = false
      12.times do
        page.send_keys(:tab)
        inside = page.evaluate_script("document.activeElement.dataset.testid") == "twin-frame"
        break if inside
      end
      expect(inside).to be(true)
      expect_visible_twin_ring
    end
  end
end
