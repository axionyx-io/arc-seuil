# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-09 (rôles attribués par groupe AD), INT-01 (rôles par groupe AD à la connexion), ADM-10
# (journal filtrable par utilisateur et période, export CSV), ADM-01 (plusieurs entités dans une instance : l'utilisateur
# rattaché à deux entités choisit la sienne, et ne voit que ses données). Parcours depuis les écrans « Rôles »,
# « Journal » et la connexion.
RSpec.describe "Parcours : groupes AD, journal, choix de l'entité (ADM-09, INT-01, ADM-10, ADM-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  def follow(href)
    page.driver.with_playwright_page do |pw|
      response = pw.context.request.get(URI.join(page.current_url, href).to_s)
      [ response.status, response.headers["content-type"].to_s.split(";").first, response.body.force_encoding("UTF-8") ]
    end
  end

  it "attribue un rôle à un groupe de l'annuaire : un membre du groupe le reçoit à sa connexion" do
    Seuil::Permissions.install_built_in_roles!
    with_tenant(acme) do # seul le groupe des administrateurs est relié, pour commencer
      GroupRoleMapping.create!(group_dn: "cn=Seuil-Admins,ou=groups,dc=acme,dc=example", role: Role.built_in.find_by!(key: "admin"))
    end
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Rôles" }
    within("[data-testid='mapping-form']") do
      fill_in "Nom distinctif du groupe (DN)", with: "cn=Seuil-Security,ou=groups,dc=acme,dc=example"
      select "Sécurité", from: "Rôle"
      click_button "Ajouter"
    end
    expect(page).to have_css("[data-testid='mapping-list']", text: "Seuil-Security") # nom du groupe, casse saisie (DN en infobulle)

    Capybara.using_session(:poste_securite) do # un membre de Seuil-Security se connecte sur son poste
      sign_in_through_ui("c.rossi")
      expect(page).to have_css("nav.sidebar", text: "Liste de surveillance")
    end
  end

  it "filtre le journal par compte et par période, puis exporte la sélection en CSV" do
    map_groups!(acme)
    Capybara.using_session(:poste_securite) { sign_in_through_ui("c.rossi") && expect(page).to(have_css("nav.sidebar")) }
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Journal" }
    fill_in "Compte", with: "c.rossi"
    fill_in "Du", with: Date.current.iso8601
    fill_in "Au", with: Date.current.iso8601
    click_button "Filtrer"
    rows = find("[data-testid='audit-rows']")
    expect(rows).to have_content("c.rossi")
    expect(rows).to have_no_content("b.keller")
    status, type, body = follow(find("[data-action='export']")[:href])
    expect([ status, type ]).to eq([ 200, "text/csv" ])
    # La connexion entre dans le journal de l'ENTITÉ quand la session y entre (session.tenant_selected) ; la connexion
    # elle-même (session.login) est dans la chaîne globale, l'entité n'étant pas encore connue à ce moment-là.
    expect(body).to include("c.rossi").and include("session.tenant_selected")
    expect(body).not_to include("b.keller")
  end

  it "laisse un compte rattaché à deux entités choisir la sienne, puis ne montre que ses données" do
    map_groups!(acme)
    hall = create(:site, name: "Hall commun", tenants: [ acme, globex ])
    Seuil::Permissions.install_built_in_roles!
    with_tenant(globex) do
      RoleAssignment.create!(user: User.find_or_create_by!(login: "a.martin") { |u| u.name = "Anne Martin" }, role: Role.built_in.find_by!(key: "reception"))
      visit_record = create(:visit, site: hall, scheduled_at: Time.current)
      create(:visit_visitor, visit: visit_record, visitor: create(:visitor, first_name: "Max", last_name: "Planck"))
    end
    with_tenant(acme) do
      visit_record = create(:visit, site: hall, scheduled_at: Time.current)
      create(:visit_visitor, visit: visit_record, visitor: create(:visitor, first_name: "Marie", last_name: "Curie"))
    end
    sign_in_through_ui("a.martin")
    expect(page).to have_button("Acme SA").and have_button("Globex SA")
    click_button "Globex SA"
    expect(page).to have_css(".brand-name", text: "Globex SA")
    within("nav.sidebar") { click_link "Visites" }
    expect(page).to have_content("Planck")
    expect(page).to have_no_content("Curie")
  end
end
