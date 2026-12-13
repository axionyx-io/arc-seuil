# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-06 : à la fin d'un exercice, la sécurité voit le rapport (durée, présents, en sécurité,
# sortis, non pointés) sur l'écran d'urgence et ouvre le PDF nominatif.
RSpec.describe "Rapport post-évacuation à l'écran (URG-06)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      create(:check_in, visit: create(:visit, site: site), site: site, visitor: create(:visitor, last_name: "Introuvable"))
    end
  end

  it "termine l'exercice puis montre le rapport et son PDF" do
    sign_in_through_ui("c.rossi")
    context = AuthContext.new(User.find_by!(login: "c.rossi"), acme)
    evacuation, = CrossTenant::Emergency.start!(site, context, drill: true)
    within("nav.sidebar") { click_link "Urgence" }
    expect(page).to have_css("[data-action='end']")
    expect(page).to have_no_css("[data-testid='trigger']") # jamais le déclenchement pendant une évacuation (régression du 13/11)
    accept_confirm { click_button "Terminer l'évacuation" }
    within("[data-testid='evacuation-report']") do
      expect(page).to have_content("présents : 1").and have_content("non pointés : 1")
      expect(page).to have_link("Rapport en PDF", href: "/app/evacuations/#{evacuation.public_id}/report.pdf")
    end
  end
end
