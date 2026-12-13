# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-03 (back-office seulement après authentification ; compte local de secours avec second
# facteur TOTP), INT-01 (synchronisation de l'annuaire à la demande). Parcours : page protégée sans session, connexion du
# compte de secours (créé par l'exploitant comme le fait `bin/rails seuil:rescue_account`) avec mot de passe puis code
# TOTP (un code faux refusé) ; puis l'administrateur lance la synchronisation depuis « Annuaire », la voit en cours puis
# terminée sans recharger la page, et en voit le résultat.
RSpec.describe "Parcours : compte de secours TOTP, synchronisation de l'annuaire (SECU-03, INT-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "refuse le back-office sans session, puis connecte le compte de secours avec son code TOTP, pas avec un faux" do
    rescue_user = create(:user, :local, login: "secours", name: "Compte de secours", password: "mot-de-passe-de-secours-123")
    Authentication::Totp.enable!(rescue_user)
    with_tenant(acme) { create(:role_assignment, user: rescue_user, role: Role.built_in.find_by!(key: "admin")) }

    visit "/app#/audit"
    expect(page).to have_field("Identifiant") # page protégée : retour à la connexion
    fill_in "Identifiant", with: "secours"
    fill_in "Mot de passe", with: "mot-de-passe-de-secours-123"
    click_button "Continuer"
    fill_in "Code", with: "000000"
    click_button "Continuer"
    expect(page).to have_field("Code") # code faux : toujours à l'étape du second facteur
    fill_in "Code", with: ROTP::TOTP.new(rescue_user.reload.otp_secret).now
    click_button "Continuer"
    expect(page).to have_css("[data-testid='signed-in']", text: "Compte de secours")
  end

  it "lance la synchronisation de l'annuaire à la demande et en montre le résultat" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Annuaire" }
    expect(page).to have_content("Aucune synchronisation pour l'instant.")
    click_button "Synchroniser maintenant"
    # Retour visible sans recharger (audit de recette du 17/11) : « en cours » tant que la passe n'est
    # pas faite, bouton désactivé, puis « terminée » et le résultat, l'écran relisant l'état seul.
    expect(page).to have_css("[data-testid='directory-running']", text: "en cours")
    expect(page).to have_button("Synchroniser maintenant", disabled: true)
    job = SolidQueue::Job.find_by!(class_name: "DirectorySyncJob")
    ActiveJob::Base.execute(job.arguments) # la synchronisation que le worker exécute
    expect(page).to have_css("[role='status']", text: "Synchronisation terminée.", wait: 10)
    expect(page).to have_no_css("[data-testid='directory-running']")
    expect(page).to have_css("[data-testid='directory-last']", text: "Dernière synchronisation")
    expect(page).to have_content(/\d+ créés/)
    # Compte actif de l'annuaire repris ; compte désactivé dans l'annuaire (e.parti) jamais actif ici.
    expect([ User.find_by(login: "d.favre")&.active, User.where(login: "e.parti", active: true).exists? ]).to eq([ true, false ])
  end
end
