# frozen_string_literal: true

# Onglet « Parcours » du Studio de la tablette (V2-14) et publication (V2-18), au geste : ouvrir le parcours d'un type,
# choisir une station, toucher une étape, enregistrer le brouillon, puis le publier maintenant.
module StudioHelpers
  def open_studio_journey(type)
    visit "/app#/admin/studio"
    # État de la coquille chargé (ligne des tablettes, au-dessus de l'onglet) avant toute mesure ou tout geste : sinon
    # elle s'insère après coup et décale l'onglet de toute sa hauteur (course vue le 07/12 sur flow_editor_stable).
    expect(page).to have_css(".studio-kiosks")
    within(".studio-tabs") { click_button "Parcours" }
    select type, from: "Type de visiteur"
    expect(page).to have_css("[data-testid='journey-line'] [role='treeitem']", minimum: 3)
  end

  def choose_station(label) = find("[data-testid='journey-line'] [role='treeitem'][aria-label^=\"#{label}\"]").click

  def add_journey_step(label)
    within("[data-testid='journey-palette']") { click_button label }
  end

  def save_and_publish_journey
    click_button "Enregistrer le brouillon"
    expect(page).to have_css("[data-testid='journey-live']", text: "Brouillon du parcours enregistré.")
    find("[data-testid='open-publish']:not([disabled])").click
    within("dialog[open]") do
      choose "Maintenant"
      click_button "Publier maintenant"
    end
    expect(page).to have_no_css("dialog[open]")
    expect(page).to have_css(".studio [role='status']", text: "Publication enregistrée.")
  end
end

RSpec.configure { |config| config.include StudioHelpers, type: :system }
