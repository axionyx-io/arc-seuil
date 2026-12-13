# frozen_string_literal: true

require "rails_helper"

# ADM-09 : l'administrateur crée un rôle personnalisé (permissions libellées, celles qu'il ne détient pas grisées),
# l'attribue à un compte de l'annuaire, et voit le refus de modifier ses propres rôles. SECU-08 : il voit le compte de
# secours verrouillé et le débloque.
RSpec.describe "Administration : rôles (ADM-09)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:user, login: "d.favre", name: "David Favre")
  end

  it "crée un rôle personnalisé et l'attribue à un compte" do
    sign_in_through_ui("b.keller")
    click_link "Rôles"
    expect(page).to have_css("[data-role='admin']", text: "intégré")
    within("[data-testid='role-form']") do
      fill_in_advanced "Identifiant interne (minuscules, chiffres, « _ »)", with: "accueil_etendu"
      fill_in "Nom", with: "Accueil étendu"
      check "Voir toutes les visites"
      expect(page).to have_field("Lire tout le carnet d'adresses", disabled: true)
      click_button "Enregistrer"
    end
    expect(page).to have_css("[data-role='accueil_etendu']", text: "Voir toutes les visites")
    within("[data-testid='assign-form']") do
      fill_in "Identifiant de l'annuaire", with: "d.favre"
      select "Accueil étendu", from: "Rôle"
      click_button "Attribuer"
    end
    expect(page).to have_css("[data-login='d.favre']", text: "Accueil étendu")
    expect(page).to have_no_css("[data-login='b.keller'] button") # pas de retrait de ses propres rôles
  end

  it "affiche un compte de secours verrouillé et le débloque (SECU-08)" do
    rescue_user = create(:user, :local, login: "secours", name: "Compte de secours", failed_logins: 10, locked_at: Time.current)
    with_tenant(acme) { create(:role_assignment, user: rescue_user, role: Role.built_in.find_by!(key: "admin"), source: "manual") }
    sign_in_through_ui("b.keller")
    click_link "Rôles"
    within("[data-login='secours']") do
      expect(page).to have_css("[data-testid='locked']", text: "compte verrouillé")
      click_button "Débloquer"
    end
    expect(page).to have_css("[role='status']", text: "Compte débloqué.")
    expect(page).to have_no_css("[data-login='secours'] [data-testid='locked']")
    expect(rescue_user.reload).not_to be_locked
  end

  it "dit en clair qu'une correspondance de groupe existe déjà" do
    sign_in_through_ui("b.keller")
    click_link "Rôles"
    within("[data-testid='mapping-form']") do
      fill_in "Nom distinctif du groupe (DN)", with: "cn=Seuil-Admins,ou=groups,dc=acme,dc=example"
      select "Administrateur", from: "Rôle"
      click_button "Ajouter"
    end
    alert = find("[role='alert']")
    expect(alert).to have_text("Groupe de l'annuaire (DN) existe déjà")
    expect(alert.text).not_to match(/Group dn|\(e\)/)
  end
end
