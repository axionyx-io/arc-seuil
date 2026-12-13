# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13 (décision d'Axionyx du 02/12 23h55 ; défaut du geste réel : badge Exos « En cours
# d'émission (simulation) » encore affiché après le passage en mode « numéro »). De l'écran à l'effet : l'administrateur
# choisit « Numéro de badge » à l'écran « Entité » ; dans « Sur site », la personne dont le badge Exos était en attente
# n'a plus aucun état Exos et le champ « Badge n° » lui est proposé.
RSpec.describe "Entité : passage en mode « numéro » avec un badge Exos en attente (V2-13)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner")
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      check_in = create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago)
      Badge.create!(check_in: check_in, access_profile: "batiment", sync_state: "pending", valid_until: 4.hours.from_now, adapter: "fake")
    end
  end

  it "n'affiche plus l'émission Exos et propose le numéro", :aggregate_failures do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/tenant"
    choose("Numéro de badge saisi par l'accueil")
    click_button "Enregistrer"
    expect(page).to have_css("[role='status']", text: "Modifications enregistrées.")
    visit "/app#/presence"
    row = find("[data-testid='presence-rows'] tr", text: "Lise Meitner")
    expect(row).to have_css("[data-testid='badge-number-input']")
    expect(row).to have_no_css("[data-testid='badge-state']")
    expect(row).to have_no_text("En cours d'émission")
  end
end
