# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16, ADM-09. (ordre d'Axionyx du 28/11, lot C) : l'écran
# Rôles ne disait pas qu'un rôle qui porte « Approuver les visites » n'a AUCUN membre joignable (sans adresse e-mail ou
# compte désactivé). La ligne du rôle le dit, et le message d'une attribution ou d'un retrait qui le laisse ainsi aussi.
RSpec.describe "Rôles : rôle d'approbation sans membre joignable (VIS-16)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    %w[b.keller a.martin c.rossi].each { |login| sign_in_through_ui(login) && Capybara.reset_sessions! } # comptes projetés
    User.find_by!(login: "a.martin").update_columns(email: nil) # rubocop:disable Rails/SkipsModelValidations
    with_tenant(acme) do
      role = create(:role, tenant: acme, key: "approbateurs", name_i18n: { "fr" => "Approbateurs", "de" => "Genehmigende", "en" => "Approvers" },
                           permissions: [ Seuil::Permissions::VISITS_APPROVE ])
      %w[a.martin c.rossi].each { |login| create(:role_assignment, user: User.find_by!(login: login), role: role) }
    end
  end

  it "avertit sur la ligne du rôle et au retrait du dernier membre joignable" do
    sign_in_through_ui("b.keller")
    click_link "Rôles"
    expect(page).to have_css("tr[data-role='approbateurs']")
    expect(page).to have_no_css("tr[data-role='approbateurs'] [data-testid='role-unreachable']")
    within("tr[data-login='c.rossi']") { find("button[aria-label*='Approbateurs']").click }
    expect(page).to have_css("[role='status']", text: "« Approbateurs » n'a plus aucun membre joignable par e-mail")
    within("tr[data-role='approbateurs']") do
      expect(page).to have_css("[data-testid='role-unreachable']", text: "Aucun membre joignable par e-mail")
    end
    expect_accessible("Rôles, rôle d'approbation sans membre joignable")
  end
end
