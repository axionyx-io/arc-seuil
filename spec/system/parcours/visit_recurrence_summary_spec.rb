# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-06
# Refonte visuelle du 27/11, point 16 : une série « Chaque jour » sautait le samedi et le dimanche sans le dire (case
# « Jours ouvrés seulement » cochée par défaut). Avant l'enregistrement, la phrase de récapitulatif dit les jours
# concernés et le nombre de visites ; ce nombre est celui des visites réellement créées, case cochée ou non.
RSpec.describe "Parcours : récapitulatif d'une série quotidienne (VIS-06)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:monday) { Date.current.next_occurring(:monday) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def prepare_daily_series(until_date)
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    fill_in "Date", with: monday.iso8601
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
    click_button "David Favre", wait: 30
    within("[data-testid='visitors']") do
      find("input[aria-label='Prénom']").fill_in(with: "Marie")
      find("input[aria-label='Nom']").fill_in(with: "Curie")
    end
    within("[data-testid='recurrence']") do
      select "Chaque jour", from: "Fréquence"
      fill_in "Jusqu'au (inclus, un an au plus)", with: until_date.iso8601
    end
  end

  def announced_count(summary) = summary[/Visites prévues : (\d+)/, 1].to_i

  def series_dates
    with_tenant(acme) { Visit.order(:scheduled_at).map { |visit| visit.scheduled_at.in_time_zone(visit.site.zone).to_date } }
  end

  it "case cochée (défaut) : dit « jour ouvré, du lundi au vendredi » et crée exactement les visites annoncées, sans week-end" do
    prepare_daily_series(monday + 18)
    summary = find("[data-testid='recurrence-summary']").text
    expect(summary).to include("Chaque jour ouvré (du lundi au vendredi, sans le samedi ni le dimanche)")
    expect(announced_count(summary)).to eq(15)
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "David Favre")
    expect(series_dates.size).to eq(announced_count(summary))
    expect(series_dates.none? { |date| date.saturday? || date.sunday? }).to be(true)
  end

  it "case décochée : dit « samedi et dimanche compris » et crée les visites du week-end aussi" do
    prepare_daily_series(monday + 18)
    within("[data-testid='recurrence']") { uncheck "Jours ouvrés seulement" }
    summary = find("[data-testid='recurrence-summary']").text
    expect(summary).to include("samedi et dimanche compris")
    expect(announced_count(summary)).to eq(19)
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "David Favre")
    expect(series_dates.size).to eq(announced_count(summary))
    expect(series_dates.count { |date| date.saturday? || date.sunday? }).to eq(4)
  end
end
