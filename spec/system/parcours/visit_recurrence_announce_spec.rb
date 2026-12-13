# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-06 (visites récurrentes : quotidienne, hebdomadaire, mensuelle, avec date de fin), VIS-12
# (annonce d'une visite d'entreprise dans l'intranet : titre, date, visiteurs, équipes concernées). Parcours : formulaire
# « Nouvelle visite » de la réception → effets : les occurrences créées aux bonnes dates ; l'annonce publiée dans le
# flux de l'intranet (celui que l'API /api/v1/announcements sert), sans nom de visiteur par défaut.
RSpec.describe "Parcours : visite récurrente et annonce intranet (VIS-06, VIS-12)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def prepare_visit(on:)
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    fill_in "Date", with: on.iso8601
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre", wait: 30 # recherche différée et annuaire : rouge sous charge 63 (14/11 00h08), même remède que VIS-10
    within("[data-testid='visitors']") do
      find("input[aria-label='Prénom']").fill_in(with: "Marie")
      find("input[aria-label='Nom']").fill_in(with: "Curie")
    end
  end

  it "crée une visite hebdomadaire jusqu'à une date de fin : une occurrence par semaine, la date de fin comprise" do
    start = Date.current + 1
    prepare_visit(on: start)
    within("[data-testid='recurrence']") do
      select "Chaque semaine", from: "Fréquence"
      fill_in "Jusqu'au (inclus, un an au plus)", with: (start + 21).iso8601
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "David Favre")
    dates = with_tenant(acme) { Visit.order(:scheduled_at).map { |visit| visit.scheduled_at.in_time_zone(visit.site.zone).to_date } }
    expect(dates).to eq([ start, start + 7, start + 14, start + 21 ])
  end

  it "publie l'annonce de la visite dans le flux de l'intranet, avec les équipes concernées et sans nom de visiteur" do
    prepare_visit(on: Date.current + 2)
    check "Annoncer cette visite sur l'intranet"
    fill_in "Titre de l'annonce", with: "Visite de Radium SA"
    fill_in "Équipes concernées (facultatif)", with: "Direction"
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "David Favre")
    feed = with_tenant(acme) { IntranetAnnouncements.feed.map(&:to_h) }
    expect(feed.map { |item| item.slice(:title, :audience, :visitors) }).to eq([ { title: "Visite de Radium SA", audience: "Direction", visitors: [] } ])
  end
end
