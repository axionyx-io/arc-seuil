# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16. (ordre d'Axionyx du 28/11, lot C) : aucun approbateur n'a d'adresse
# e-mail. L'hôte le lit dès qu'il choisit le type à approuver, puis à l'enregistrement ; l'approbateur, qui ne reçoit
# aucun e-mail, voit « 1 à approuver » dans la barre du haut et ouvre la visite ; l'administrateur le lit sur la fiche
# du type.
RSpec.describe "Approbation sans approbateur joignable (VIS-16)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults!.each { |t| t.update!(requires_approval: true) } }
  end

  def drop_addresses!(ids) = User.where(id: ids).find_each { |u| u.update_columns(email: nil) } # rubocop:disable Rails/SkipsModelValidations

  def approvers_of(login)
    host = User.find_by!(login: login)
    with_tenant(acme) { VisitApproval.approvers(Visit.new(host_user: host, created_by: host)).map(&:id) }
  end

  def holders
    with_tenant(acme) do
      RoleAssignment.joins(:role).where("JSON_CONTAINS(roles.permissions, ?)", Seuil::Permissions::VISITS_APPROVE.to_json).pluck(:user_id)
    end
  end

  def book_as_host
    click_link "Visites"
    click_link "Nouvelle visite"
    expect(page).to have_css("[data-testid='approval-unreachable']", text: "personne ne sera prévenu")
    fill_in "Date", with: 3.days.from_now.to_date.iso8601
    within("[data-testid='visitors']") do
      find("input[aria-label='Nom']").fill_in(with: "Curie")
      find("input[aria-label='E-mail']").fill_in(with: "marie@radium.example")
    end
    click_button "Enregistrer la visite"
  end

  it "le dit à l'hôte au choix et à l'enregistrement, et compte la visite dans la barre de l'approbateur" do
    sign_in_through_ui("b.keller") # comptes projetés une première fois
    Capybara.reset_sessions!
    sign_in_through_ui("d.favre")
    drop_addresses!(approvers_of("d.favre"))
    book_as_host
    expect(page).to have_css("[role='status']", text: "Aucun approbateur n'a pu être prévenu par e-mail")
    expect(page).to have_css("[data-testid='visits']", text: "En attente d'approbation")

    Capybara.reset_sessions!
    sign_in_through_ui("b.keller")
    within(".topbar") { find("[data-testid='approvals-pending']", text: "1 à approuver").click }
    expect(page).to have_css("[data-testid='approval']", text: "David Favre")
    expect_accessible("Approbations depuis le compteur de la barre")
    # Le compteur tient dans la barre d'un téléphone (390 px) sans déborder en largeur.
    page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: 390, height: 844 }) }
    # Sous 480 px : icône et badge « 1 », nom accessible « 1 à approuver » (28/11 20h18).
    expect(page).to have_css("[data-testid='approvals-pending'][aria-label='1 à approuver'] .topbar-count-badge", text: "1")
    expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to be(true)
    page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: 1440, height: 900 }) }

    # Fiche du type : plus personne qui détient « Approuver les visites » n'a d'adresse (d.favre compris).
    drop_addresses!(holders)
    visit "/app#/admin/visitor_types"
    click_link "Visiteur"
    expect(page).to have_css("[data-testid='approvers-unreachable']", text: "n'a d'adresse e-mail")
  end
end
