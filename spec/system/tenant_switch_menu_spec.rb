# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-01, §4-a
# Audit neutre du 26/11 : « Pas d'entrée « changer d'entité » dans le menu : il faut rouvrir /app/tenant_selections ».
RSpec.describe "Back-office : changer d'entité depuis le menu", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before do
    create(:site, tenants: [ acme ])
    create(:site, tenants: [ globex ])
    map_groups!(acme)
    map_groups!(globex)
  end

  it "propose « Changer d'entité » à qui a un rôle dans deux entités, et pas aux autres" do
    sign_in_through_ui("d.favre")
    find("[data-testid='account-menu']").click
    expect(page).to have_no_link("Changer d'entité")
    user = User.find_by!(login: "d.favre")
    with_tenant(globex) { RoleAssignment.create!(user: user, role: Role.find_by!(key: "host"), source: "manual") }
    visit "/app"
    choice = page.has_button?("Globex SA", wait: 2)
    click_button "Acme SA" if choice
    find("[data-testid='account-menu']").click
    click_link "Changer d'entité"
    expect(page).to have_button("Globex SA")
  end
end
