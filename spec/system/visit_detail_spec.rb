# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-08, NOT-02
RSpec.describe "Back-office : modifier, annuler une visite, renvoyer l'invitation (VIS-08, NOT-02)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before { map_groups!(acme) }

  # Jour J+n à l'heure murale de Zurich : jamais une date fixe, qui devient passée et que le serveur refuse alors de
  # modifier (piège noté dans docs/developpement.md, rouge du 02/12 sur « 02/12/2026 10:00 »).
  def zurich_at(days, hour, minute = 0)
    zone = Time.find_zone!("Europe/Zurich")
    day = zone.now.to_date + days
    zone.local(day.year, day.month, day.day, hour, minute)
  end

  def open_visit
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    record = with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:visit, site: site, visitor_type: type, host_user: User.find_by!(login: "d.favre"),
                     scheduled_at: zurich_at(1, 10)).tap do |v| # 10:00 à Zurich demain, quel que soit le navigateur
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      end
    end
    visit "/app#/visits"
    within("[data-testid='visits']") { expect(page).to have_content("10:00") }
    find("[data-action='open']").click
    expect(page).to have_css("[data-testid='when']", text: "10:00")
    record
  end

  def mails = with_tenant(acme) { Notification.order(:id).pluck(:template) }

  it "laisse l'hôte modifier l'heure, affichée dans le fuseau du site" do
    record = open_visit
    fill_in "Heure (Europe/Zurich)", with: "11:30"
    click_button "Enregistrer les modifications"
    expect(page).to have_css("[data-testid='action-feedback']", text: "Visite modifiée ; les visiteurs ont été prévenus.")
    expect(page).to have_css("[data-testid='when']", text: "11:30")
    expect(record.reload.scheduled_at).to eq(zurich_at(1, 11, 30))
    expect(mails).to eq(%w[visitor_mailer.updated])
  end

  it "laisse l'hôte renvoyer l'invitation puis annuler, après confirmation" do
    open_visit
    click_button "Renvoyer l'invitation"
    expect(page).to have_css("[data-testid='action-feedback']", text: "Invitation renvoyée (visiteurs : 1).")
    expect(page).to have_button("Annuler la visite", disabled: true)
    check "Je confirme l'annulation ; les visiteurs seront prévenus par e-mail."
    click_button "Annuler la visite"
    expect(page).to have_css("[data-testid='status']", text: "Annulée")
    expect(page).to have_no_css("[data-testid='visit-edit']")
    expect(mails).to eq(%w[visitor_mailer.invitation visitor_mailer.cancelled])
  end

  # Démo du 12/11/2026 : l'adresse d'une visite d'une autre entité affichait « Une erreur est survenue. ». Message clair,
  # identique pour une fiche qui n'existe pas : rien ne dit si la visite existe ailleurs (ADM-01, SECU-04).
  it "dit « fiche introuvable » pour une visite d'une autre entité comme pour une visite inexistante" do
    globex = create(:tenant, :globex)
    other = with_tenant(globex) do
      create(:visit, site: create(:site, name: "Globex — siège", tenants: [ globex ]), visitor_type: VisitorType.install_defaults!.first)
    end
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    [ other.public_id, SecureRandom.uuid ].each do |id|
      visit "/app#/visits/#{id}"
      expect(page).to have_css("[role='alert']", text: "Fiche introuvable : elle n'existe pas ou n'est pas accessible avec votre compte.")
      expect(page).to have_no_content("Une erreur est survenue")
    end
  end

  # Audit neutre du 26/11 (« page figée ») : en passant d'une visite à une autre par l'adresse, sans
  # recharger, l'ancienne fiche restait affichée et l'enregistrement partait vers elle (mauvaise visite modifiée,
  # e-mail au mauvais visiteur).
  it "change de fiche quand l'adresse change de visite, et enregistre la visite affichée" do
    first = open_visit
    other = with_tenant(acme) do
      create(:visit, site: site, visitor_type: first.visitor_type, host_user: first.host_user, scheduled_at: zurich_at(2, 14)).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner", email: "lise@fission.example"))
      end
    end
    execute_script("window.location.hash = '#/visits/#{other.public_id}'")
    expect(page).to have_css("[data-testid='when']", text: "14:00")
    expect(page).to have_content("Lise Meitner")
    fill_in "Heure (Europe/Zurich)", with: "15:30"
    click_button "Enregistrer les modifications"
    expect(page).to have_css("[data-testid='action-feedback']", text: "Visite modifiée")
    expect([ first.reload.scheduled_at, other.reload.scheduled_at ]).to eq([ zurich_at(1, 10), zurich_at(2, 15, 30) ])
    expect(with_tenant(acme) { Notification.pluck(:visit_id, :recipient) }).to eq([ [ other.id, "lise@fission.example" ] ])
  end
end
