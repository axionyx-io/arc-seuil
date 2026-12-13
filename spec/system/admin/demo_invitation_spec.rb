# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-15, INT-11
# Audit neutre du 26/11 : la démo n'offrait aucun moyen de déposer une invitation Outlook. De l'écran Intégrations (mode
# démonstration) à l'invitation reçue dans Visites, marquée non authentifiée.
RSpec.describe "Démonstration : invitation Outlook simulée de l'écran à la visite proposée", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
  end

  it "envoie l'invitation simulée et la retrouve, non authentifiée, dans Visites" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/integrations"
    within("[data-testid='demo-invitation']") do
      fill_in "Objet de la réunion", with: "Revue AUDIT simulée"
      find_by_id("demo-inv-date").fill_in(with: 3.days.from_now.in_time_zone("Europe/Zurich").to_date.iso8601)
      find_by_id("demo-inv-time").fill_in(with: "10:00")
      fill_in "Invité externe : nom", with: "Marie Curie"
      fill_in "Invité externe : e-mail", with: "marie@radium.example"
      click_button "Envoyer l'invitation simulée"
    end
    expect(page).to have_css("[data-testid='demo-invitation-sent']")
    within("nav.sidebar") { click_link "Visites" }
    within("[data-testid='invitations']") do
      expect(page).to have_content("Revue AUDIT simulée")
      expect(page).to have_css("[data-testid='unauthenticated']")
    end
  end
end
