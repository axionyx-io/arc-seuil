# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-15 (pré-annonce depuis Outlook : invitation envoyée à l'adresse dédiée), INT-11 (Outlook →
# Seuil). De la boîte (message au format d'Outlook relevé par le job) à la visite créée et à l'invitation du visiteur.
RSpec.describe "Parcours : invitation Outlook confirmée par l'hôte (VIS-15)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    trust_authserv! # message d'exemple authentifié par « notre » serveur (dmarc=pass aligné) ; pose aussi dig → original
    allow(Seuil.config).to receive(:dig).with(:invitations, :address).and_return("visites@acme.example")
  end

  it "relève l'invitation envoyée à la boîte dédiée, puis l'hôte crée la visite préremplie d'un clic" do
    sign_in_through_ui("d.favre") # compte projeté depuis l'annuaire
    email = User.find_by!(login: "d.favre").email
    start = 3.days.from_now.in_time_zone("Europe/Zurich").change(hour: 10)
    Seuil::Adapters::Mailbox::Fake.deliver!(outlook_invitation(organizer: email, start: start.strftime("%Y%m%dT%H%M%S"),
                                                               finish: (start + 90.minutes).strftime("%Y%m%dT%H%M%S")))
    InboundInvitationsJob.perform_now

    within("nav.sidebar") { click_link "Visites" }
    within("[data-testid='invitations']") do
      expect(page).to have_content("Revue de projet avec Radium").and have_content("Marie Curie, Pierre Curie")
      click_button "Créer la visite"
    end
    expect(page).to have_field("Date", with: start.to_date.iso8601)
    within("[data-testid='visitors']") { expect(all("input[aria-label='Nom']").map(&:value)).to eq(%w[Curie Curie]) }
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Marie Curie")
    expect(page).to have_no_css("[data-testid='invitations']")
    visit = with_tenant(acme) { Visit.sole }
    expect(visit.scheduled_at).to eq(start)
    expect(visit.duration_min).to eq(90)
    expect(with_tenant(acme) { InboundInvitation.sole.status }).to eq("confirmed")
    expect(with_tenant(acme) { Notification.where(template: "visitor_mailer.invitation").pluck(:recipient) })
      .to contain_exactly("marie@radium.example", "pierre@radium.example")
  end

  # Revue sécurité 5d3c081 (LOW rendu bloquant, usurpation) : avertissement fort, aucun invité prérempli, l'hôte ajoute
  # lui-même chaque invité proposé.
  it "avertit d'une invitation non authentifiée et ne reprend aucun invité sans que l'hôte l'ajoute lui-même" do
    sign_in_through_ui("d.favre")
    email = User.find_by!(login: "d.favre").email
    # Jamais une date fixe qui deviendra passée (docs/developpement.md, tests liés à l'heure) : la date d'exemple du 20/11 l'était au 27/11.
    start = 3.days.from_now.in_time_zone("Europe/Zurich").change(hour: 10)
    Seuil::Adapters::Mailbox::Fake.deliver!(outlook_invitation(organizer: email, auth: false, start: start.strftime("%Y%m%dT%H%M%S"),
                                                               finish: (start + 90.minutes).strftime("%Y%m%dT%H%M%S")))
    InboundInvitationsJob.perform_now

    within("nav.sidebar") { click_link "Visites" }
    within("[data-testid='invitations']") do
      expect(page).to have_css("[data-testid='unauthenticated']", text: "PAS authentifié")
      click_button "Créer la visite"
    end
    expect(page).to have_css("[data-testid='invitation-unauthenticated']", text: "Aucun invité n'est repris d'office")
    within("[data-testid='visitors']") { expect(all("input[aria-label='Nom']").map(&:value)).to eq([ "" ]) }
    within(find("[data-testid='proposed-guest']", text: "Marie Curie")) { click_button "Ajouter cet invité" }
    within("[data-testid='visitors']") { expect(all("input[aria-label='Nom']").map(&:value)).to eq([ "Curie" ]) }
    expect(page).to have_no_css("[data-testid='proposed-guest']", text: "Marie Curie")
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Marie Curie")
    expect(with_tenant(acme) { Notification.where(template: "visitor_mailer.invitation").pluck(:recipient) }).to eq([ "marie@radium.example" ])
  end
end
