# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-01 (nom affiché de l'entité). (ordre d'Axionyx du 28/11, lot C) : après un
# renommage, la barre du haut des AUTRES sessions (autre compte, autre onglet) gardait l'ancien nom jusqu'au
# rechargement ; 31a5b5d5 ne corrigeait que l'onglet qui enregistre. Signal sans donnée (TenantChannel) puis relecture
# du contexte en HTTP ; relecture aussi au retour sur l'onglet (visibilitychange) quand le signal a été manqué.
RSpec.describe "Barre du haut : nom de l'entité à jour dans toutes les sessions (ADM-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "montre le nouveau nom à une autre session, sans recharger, en moins de 5 s", :realtime do
    Capybara.using_session(:reception) do
      sign_in_through_ui("a.martin")
      expect(page).to have_css(".brand-name", text: "Acme SA")
      page.execute_script("window.__notReloaded = true")
    end
    Capybara.using_session(:admin) do
      sign_in_through_ui("b.keller")
      visit "/app#/admin/tenant"
      fill_in "Nom de l'entité", with: "Acme Renommée SA"
      click_button "Enregistrer"
      expect(page).to have_css(".brand-name", text: "Acme Renommée SA")
    end
    Capybara.using_session(:reception) do
      expect(page).to have_css(".brand-name", text: "Acme Renommée SA", wait: 5)
      expect(page.evaluate_script("window.__notReloaded")).to be(true)
    end
  end

  it "relit le nom au retour sur l'onglet, même sans signal (renommage hors de l'écran)" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css(".brand-name", text: "Acme SA")
    acme.update!(name: "Acme Hors Écran SA")
    page.execute_script("window.__notReloaded = true; document.dispatchEvent(new Event('visibilitychange'))")
    expect(page).to have_css(".brand-name", text: "Acme Hors Écran SA", wait: 5)
    expect(page.evaluate_script("window.__notReloaded")).to be(true)
  end
end
