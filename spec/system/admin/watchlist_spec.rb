# frozen_string_literal: true

require "rails_helper"

# SEC-01 : la sécurité ajoute une personne interdite, la retrouve, la voit « à revoir » après un an et confirme sa revue.
RSpec.describe "Sécurité : liste de surveillance (SEC-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "ajoute, recherche et revoit une entrée" do
    with_tenant(acme) { create(:watchlist_entry, last_name: "Ancien", reviewed_at: 400.days.ago) }
    sign_in_through_ui("c.rossi")
    click_link "Liste de surveillance"
    expect(page).to have_css("[data-testid='watchlist-due']", text: "Entrées non revues depuis un an : 1")
    within("[data-testid='watchlist-form']") do
      fill_in "Prénom", with: "Ivan"
      fill_in "Nom", with: "Interdit"
      fill_in "Entreprise", with: "Fraude SA"
      fill_in "Motif", with: "Vol de matériel"
      click_button "Enregistrer"
    end
    expect(page).to have_css("[data-entry='Interdit']", text: "Interdit")
    fill_in "Rechercher", with: "fraude"
    expect(page).to have_no_css("[data-entry='Ancien']")
    fill_in "Rechercher", with: ""
    within("[data-entry='Ancien']") { click_button "Confirmer après revue" }
    expect(page).to have_no_css("[data-testid='watchlist-due']")
  end

  it "affiche en direct l'alerte d'une arrivée et laisse la sécurité la lever (SEC-02)", :realtime do
    hall = create(:site, name: "Hall", tenants: [ acme ])
    entry = with_tenant(acme) { create(:watchlist_entry, first_name: "Ivan", last_name: "Interdit", kind: "banned") }
    sign_in_through_ui("c.rossi")
    click_link "Liste de surveillance"
    expect(page).to have_css("[data-testid='watchlist-alerts']", text: "Aucune alerte")
    arrived = with_tenant(acme) do
      check_in = create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "Ivan", last_name: "Interdit"))
      ArrivalRecorder.after_arrival!(check_in)
      WatchlistNotifyJob.perform_now(1, true) # le job de notification que la file exécuterait
      check_in.arrived_at
    end
    expect(page).to have_css("[data-alert-state='open']", text: "Ivan Interdit", wait: 10)
    # Heure d'arrivée dans le fuseau du site (Europe/Zurich), pas celui du navigateur (UTC ici).
    expect(page).to have_css("[data-alert-state='open']", text: arrived.in_time_zone(hall.time_zone).strftime("%H:%M"))
    expect(page).to have_css("[data-alert-state='open']", text: "Correspond exactement à « #{entry.first_name} #{entry.last_name} »")
    click_button "Lever (fausse alerte)"
    expect(page).to have_css("[data-alert-state='cleared']", text: "Levée par Chiara Rossi")
  end

  it "n'apparaît pas dans le menu de la réception" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    expect(page).to have_no_link("Liste de surveillance")
  end
end
