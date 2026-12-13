# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-03, SECU-08 (2FA tous comptes, ajout Axionyx 27/11). Parcours : l'administrateur active
# « double authentification obligatoire » dans les réglages de l'entité (la phrase sur la connexion unique est visible)
# et s'enrôle aussitôt,
# puis un collaborateur de l'annuaire se connecte : mot de passe, enrôlement imposé (QR et clé, un code faux refusé, le
# bon accepté), codes de secours montrés une fois, back-office ; à la connexion suivante le code TOTP est demandé.
RSpec.describe "Parcours : double authentification des comptes de l'annuaire (SECU-03, SECU-08)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  def sign_out!
    find("[data-testid='account-menu']").click
    click_button "Se déconnecter"
    expect(page).to have_field("Identifiant")
  end

  it "réglage activé par l'administrateur, enrôlement imposé puis code demandé à chaque connexion" do
    sign_in_through_ui("b.keller")
    expect(page).to have_css("[data-testid='signed-in']", text: "Beat Keller")
    visit "/app#/admin/tenant"
    within("[data-testid='tenant-settings']") do
      expect(page).to have_content("Connexion unique (SSO)")
      check "two_factor_required"
      click_button "Enregistrer"
    end
    # L'administrateur non enrôlé qui exige la 2FA perd ses sessions et s'enrôle aussitôt.
    expect(page).to have_css("h1", text: "Double authentification")
    expect(acme.reload.two_factor_required).to be(true)
    admin_secret = find("[data-testid='totp-secret']")["data-secret"]
    fill_in "Code", with: ROTP::TOTP.new(admin_secret).now
    click_button "Continuer"
    expect(page).to have_css("[data-testid='backup-codes'] [data-backup-code]", count: Authentication::Totp::BACKUP_CODES)
    click_link "Continuer vers le back-office"
    expect(page).to have_css("[data-testid='signed-in']", text: "Beat Keller")
    sign_out!

    sign_in_through_ui("a.martin")
    expect(page).to have_css("h1", text: "Double authentification")
    expect(page).to have_css("img[data-testid='totp-qr']")
    secret = find("[data-testid='totp-secret']")["data-secret"]
    fill_in "Code", with: "000000"
    click_button "Continuer"
    expect(page).to have_css("[role='alert']", text: "Code incorrect")
    fill_in "Code", with: ROTP::TOTP.new(secret).now
    click_button "Continuer"

    expect(page).to have_css("[data-testid='backup-codes'] [data-backup-code]", count: Authentication::Totp::BACKUP_CODES)
    click_link "Continuer vers le back-office"
    expect(page).to have_css("[data-testid='signed-in']", text: "Anne Martin")
    sign_out!

    travel 31.seconds do
      sign_in_through_ui("a.martin")
      expect(page).to have_css("h1", text: "Deuxième facteur")
      fill_in "Code", with: ROTP::TOTP.new(secret).now
      click_button "Continuer"
      expect(page).to have_css("[data-testid='signed-in']", text: "Anne Martin")
    end
  end
end
