# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10 (carnet d'adresses). Audit de recette du 17/11 : le carnet n'affichait
# que 20 fiches, sans pagination visible. Pager.vue, au-dessus du tableau : plage, total (carnet), page, boutons ;
# même composant pour les visites et le journal. Contre-épreuve : sur 950d2ac4, ni plage ni total au-dessus du tableau.
RSpec.describe "Pagination visible des listes du back-office (VIS-10)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "montre au-dessus du carnet la plage et le total, et passe à la page suivante" do
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    host = User.find_by!(login: "d.favre")
    with_tenant(acme) { 25.times { |i| create(:visitor, owner_user: host, first_name: "Fiche", last_name: format("Numéro %02d", i)) } }
    click_link "Carnet d'adresses"
    pager = find("[data-testid='pager']")
    expect(pager).to have_content("1–20 sur 25").and have_content("Page 1")
    expect(page).to have_css("[data-testid='pager'] + table[data-testid='visitors']") # au-dessus du tableau
    expect(page).to have_css("[data-testid='visitors'] tbody tr", count: 20)
    within(pager) { click_button "Page suivante" }
    expect(page).to have_css("[data-testid='pager']", text: "21–25 sur 25")
    expect(page).to have_css("[data-testid='visitors'] tbody tr", count: 5)
    expect(page).to have_css("[data-testid='pager']", text: "Page 2")
    expect(page).to have_no_button("Page suivante")
  end
end
