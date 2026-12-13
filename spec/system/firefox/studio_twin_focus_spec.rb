# frozen_string_literal: true

require "rails_helper"

# Regeste clavier G du 07/12 (Axionyx, 07:45 UTC), M2 : dans Firefox, le Tab qui ENTRE dans la tablette
# (le cadre devient l'élément actif de la page) ne donnait aucun anneau : la page parente ne reçoit ni focusout, ni blur,
# ni message ; l'anneau n'arrivait qu'au Tab suivant. Cet exemple rejoue CE Tab d'entrée, sans Tab de plus, puis la
# sortie par Maj+Tab et le retour par Tab, à 1440 et 390 px.
# Exigences couvertes : V2-17 (jumeau de tablette), WCAG 2.4.7, 1.4.11.
RSpec.describe "Firefox : anneau du jumeau de tablette au Tab d'entrée", :firefox, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich")
    driven_by :firefox_desktop
    map_groups!(acme)
  end

  def active = page.evaluate_script("document.activeElement.dataset.testid")

  # Tab (ou Maj+Tab) jusqu'à ce que l'élément actif soit (ou cesse d'être) le cadre de la tablette.
  def tab_until(inside:, keys: :tab)
    12.times do
      break if (active == "twin-frame") == inside

      page.send_keys(keys)
    end
  end

  [ 1440, 390 ].each do |width|
    it "à #{width} px : l'anneau paraît dès le Tab qui entre dans la tablette" do
      page.current_window.resize_to(width, 900)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/studio"
      frame = find("iframe.tablet-twin__screen", wait: 10)
      within_frame(frame) { expect(page).to have_css("#kiosk .kiosk-screen", wait: 15) }
      find("[data-testid='full-enter']").click
      expect(active).to eq("full-exit")
      tab_until(inside: true)
      expect(active).to eq("twin-frame")
      expect(page).to have_css(".tablet-twin__device--focused", wait: 2) # sans aucun Tab de plus
      expect_visible_twin_ring

      # Sortie par Maj+Tab (dans Firefox, le premier Maj+Tab mène au dernier bouton DE la tablette : le focus y reste,
      # l'anneau aussi), puis retour par Tab : l'anneau paraît de nouveau au Tab d'entrée.
      tab_until(inside: false, keys: %i[shift tab])
      expect(active).not_to eq("twin-frame")
      expect(page).to have_no_css(".tablet-twin__device--focused", wait: 2)
      tab_until(inside: true)
      expect(active).to eq("twin-frame")
      expect(page).to have_css(".tablet-twin__device--focused", wait: 2)
    end
  end
end
