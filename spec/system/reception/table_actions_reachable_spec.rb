# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-02, REC-03, REC-05, CDC §7.5. :
# sur un écran de 1024×768, la colonne des actions de
# « Sur site » (« Émettre un badge », « Étiquette », « Enregistrer le départ ») était COUPÉE à droite par la carte et
# inatteignable sans savoir qu'il fallait faire défiler le tableau ; à 1180 et 1366, correcte. Chaque bouton d'action
# d'un tableau du back-office (Sur site, Registre, Visites, Colis) est entier sous les yeux, sans rien faire défiler, à
# 1024×768, en portrait 768×1024 et à 1366×768 ; la page ne défile pas de côté.
RSpec.describe "Back-office : boutons d'action des tableaux atteignables à 1024 px", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Siège — Combe-Aubert", tenants: [ acme ]) }

  before { seed_on_site_tables!(acme, site) }

  def resize(width, height) = page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: width, height: height) }

  def no_sideways_scroll!(label)
    expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= page.evaluate_script("window.innerWidth"), label
  end

  def shot(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/n102-#{name}.png").to_s) }
  end

  [ [ 1024, 768 ], [ 768, 1024 ], [ 1366, 768 ] ].each do |width, height|
    it "#{width}×#{height} : Sur site, Registre, Visites et Colis, chaque action atteignable" do
      sign_in_through_ui("a.martin")
      expect(page).to have_css("[data-testid='signed-in']")
      resize(width, height)
      problems = {}

      visit "/app#/presence"
      expect(page).to have_css("[data-testid='presence-rows'] [data-action='depart']", count: 3)
      shot("#{width}-sur-site")
      problems["Sur site"] = unreachable_actions("[data-testid='presence-rows'] tbody :is(button, a)")
      no_sideways_scroll!("Sur site")

      visit "/app#/registry"
      expect(page).to have_css("main table tbody tr", minimum: 3)
      shot("#{width}-registre")
      problems["Registre"] = unreachable_actions("main table tbody :is(button, a)")
      no_sideways_scroll!("Registre")

      visit "/app#/visits"
      expect(page).to have_css("main table tbody tr", minimum: 1)
      shot("#{width}-visites")
      problems["Visites"] = unreachable_actions("main table tbody :is(button, a)")
      no_sideways_scroll!("Visites")

      visit "/app#/parcels"
      expect(page).to have_css("main table tbody tr", minimum: 2)
      shot("#{width}-colis")
      problems["Colis"] = unreachable_actions("main table tbody :is(button, a)")
      no_sideways_scroll!("Colis")

      expect(problems.reject { |_, v| v.empty? }).to eq({})
    end
  end
end
