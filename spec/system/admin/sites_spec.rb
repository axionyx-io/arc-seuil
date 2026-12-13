# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : paramétrage d'un site (ADM-02, ADM-03)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    create(:site, name: "Hall commun", tenants: [ globex, acme ])
  end

  it "règle les textes et les hôtes disponibles d'un site, et laisse le bâtiment partagé en lecture" do
    sign_in_through_ui("b.keller")

    click_link "Sites"
    within("[data-testid='sites']") do
      expect(page).to have_content("Accueil partagé")
      click_link "Hall commun"
    end
    expect(page).to have_content("gérés par l'entité principale")
    expect(page).to have_field("Nom du site", disabled: true)

    click_link "Sites"
    click_link "Acme — siège"
    type_rich("waiting_area", "Salon du rez-de-chaussée") # éditeur riche (V2 point 15)
    choose "Seulement les hôtes choisis"
    fill_in "Ajouter un hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")

    page.refresh
    expect(rich_editor("waiting_area")).to have_text("Salon du rez-de-chaussée")
    within("[data-testid='hosts']") { expect(page).to have_content("David Favre") }
  end
end
