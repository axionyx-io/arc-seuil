# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-09 (tableau de l'hôte : à venir, en cours). Revue du 12/11 (T14) : l'accueil d'un hôte
# n'affichait qu'un bouton ; il montre ses prochaines visites et ses visiteurs sur site, jamais ceux d'un autre hôte.
RSpec.describe "Accueil de l'hôte", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "montre à l'hôte ses prochaines visites et ses visiteurs présents, sans ceux des autres" do
    favre = create(:user, login: "d.favre", name: "David Favre")
    with_tenant(acme) do
      upcoming = create(:visit, site: site, host_user: favre, scheduled_at: 3.days.from_now, purpose: "Audit qualité")
      create(:visit_visitor, visit: upcoming, visitor: create(:visitor, first_name: "Aline", last_name: "Aubert"))
      here = create(:visit, site: site, host_user: favre, status: "arrived", scheduled_at: 1.hour.ago)
      create(:check_in, visit: here, site: site, visitor: create(:visitor, first_name: "Bastien", last_name: "Barras"), arrived_at: 50.minutes.ago)
      other = create(:visit, site: site, host_user: create(:user, login: "autre.hote"), scheduled_at: 2.days.from_now)
      create(:visit_visitor, visit: other, visitor: create(:visitor, first_name: "Céline", last_name: "Chappuis"))
    end
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    within("[data-testid='home-my-visits']") do
      expect(page).to have_content("Mes prochaines visites").and have_content("Aline Aubert").and have_content("Acme — siège")
      expect(page).to have_no_content("Céline Chappuis")
    end
    within("[data-testid='home-my-present']") { expect(page).to have_content("Bastien Barras") }
    expect(page).to have_no_css("[data-testid='home-kpis']") # le registre du site reste à la réception
  end
end
