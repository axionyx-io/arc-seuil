# frozen_string_literal: true

require "rails_helper"

# Base+1, mineurs Firefox du regeste clavier G (Axionyx, 07/12 08:24 UTC), en plein écran « Essayer la
# tablette » :
# 1. après un tour complet au Tab, Échap sort bien du plein écran mais le focus tombe sur BODY au lieu de revenir sur
#    « Essayer la tablette » (jusqu'au rechargement) ;
# 2. au Tab qui entre dans la tablette, le bouton quitté garde son anneau en même temps que la tablette (deux anneaux).
# Exigences couvertes : V2-17 (jumeau de tablette), WCAG 2.4.3 (ordre du focus), 2.4.7 (focus visible, un seul).
RSpec.describe "Firefox : sortie du plein écran et anneau unique du jumeau de tablette", :firefox, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich")
    driven_by :firefox_desktop
    map_groups!(acme)
  end

  def active = page.evaluate_script("document.activeElement.dataset.testid || document.activeElement.tagName")

  def open_full(width)
    page.current_window.resize_to(width, 900)
    sign_in_through_ui("b.keller")
    visit "/app#/admin/studio"
    frame = find("iframe.tablet-twin__screen", wait: 10)
    within_frame(frame) { expect(page).to have_css("#kiosk .kiosk-screen", wait: 15) }
    find("[data-testid='full-enter']").click
    expect(active).to eq("full-exit")
  end

  def tab_into_twin
    12.times do
      break if active == "twin-frame"

      page.send_keys(:tab)
    end
    expect(active).to eq("twin-frame")
  end

  # Focus rendu au tour suivant (nextTick) : lu quelques fois avant de juger.
  def active_eventually(expected)
    6.times { break if active == expected; sleep 0.25 }
    active
  end

  [ 1440, 390 ].each do |width|
    it "à #{width} px : après un tour complet au Tab, Échap rend le focus à « Essayer la tablette »" do
      open_full(width)
      went_in = false
      40.times do # un tour complet : la barre, puis toute la tablette, au-delà de son dernier bouton
        page.send_keys(:tab)
        went_in ||= active == "twin-frame"
      end
      expect(went_in).to be(true)
      page.send_keys(:escape)
      expect(page).to have_no_css("[data-testid='full-exit']", wait: 3)
      expect(active_eventually("full-enter")).to eq("full-enter")
    end

    it "à #{width} px : au Tab qui entre dans la tablette, un seul anneau (aucun bouton de la page ne garde le sien)" do
      open_full(width)
      tab_into_twin
      expect(page).to have_css(".tablet-twin__device--focused", wait: 2)
      ringed = page.evaluate_script(<<~JS)
        [...document.querySelectorAll("button, a, select, input, [tabindex]")].filter((el) => {
          const cs = getComputedStyle(el);
          return cs.outlineStyle !== "none" && parseFloat(cs.outlineWidth) > 0;
        }).map((el) => el.dataset.testid || el.textContent.trim().slice(0, 30))
      JS
      expect(ringed).to eq([])
    end
  end
end
