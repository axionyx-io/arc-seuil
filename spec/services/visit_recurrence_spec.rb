# frozen_string_literal: true

require "rails_helper"

RSpec.describe VisitRecurrence do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:start) { Time.find_zone("Europe/Zurich").parse("2026-10-05 10:00") } # lundi

  around { |example| travel_to(Time.zone.parse("2026-10-01 08:00")) { with_tenant(acme) { example.run } } }

  def series_for(freq:, until_date:, interval: 1, weekdays_only: false)
    rule, errors = described_class.parse({ freq: freq, interval: interval, until: until_date, weekdays_only: weekdays_only }, start)
    expect(errors).to eq({})
    parent = create(:visit, site: site, scheduled_at: start, recurrence: rule)
    create(:visit_visitor, visit: parent)
    described_class.extend!(parent)
    described_class.series(parent).order(:scheduled_at).to_a
  end

  it "crée 8 visites liées pour une visite hebdomadaire sur 8 semaines, à 10:00 malgré le passage à l'heure d'hiver" do
    visits = series_for(freq: "weekly", until_date: "2026-11-23")
    expect(visits.size).to eq(8)
    expect(visits.map { |v| v.scheduled_at.in_time_zone("Europe/Zurich").strftime("%a %H:%M") }.uniq).to eq([ "Mon 10:00" ])
    expect(visits.drop(1).map(&:recurrence_parent_id).uniq).to eq([ visits.first.id ])
    expect(visits.map { |v| v.visit_visitors.count }.uniq).to eq([ 1 ])
  end

  it "suit les jours ouvrés, les fins de mois et l'intervalle" do
    expect(series_for(freq: "daily", until_date: "2026-10-18", weekdays_only: true).size).to eq(10)
    monthly = series_for(freq: "monthly", until_date: "2027-03-31", interval: 2)
    expect(monthly.map { |v| v.scheduled_at.to_date.month }).to eq([ 10, 12 ]) # horizon de 90 jours
  end

  it "ne génère que 90 jours à l'avance, puis le job quotidien prolonge sans doublon" do
    visits = series_for(freq: "daily", until_date: "2027-06-30")
    expect(visits.size).to eq(87) # du 5 octobre au 30 décembre
    described_class.extend!(visits.first)
    expect(described_class.series(visits.first).count).to eq(87)
    travel_to 30.days.from_now # sans bloc : l'exemple tourne déjà sous une heure figée
    RecurringVisitsJob.perform_now
    expect(described_class.series(visits.first).count).to eq(117)
  end

  it "refuse une fréquence inconnue, un intervalle hors bornes, une fin avant le début ou au-delà d'un an" do
    [ { freq: "yearly", until: "2026-12-01" }, { freq: "daily", interval: 13, until: "2026-12-01" },
      { freq: "daily", until: "2026-10-01" }, { freq: "daily", until: "2027-10-06" }, { freq: "weekly", until: "demain" } ].each do |raw|
      expect(described_class.parse(raw, start).last).not_to be_empty, raw.inspect
    end
    expect(described_class.parse({}, start)).to eq([ nil, {} ])
  end

  it "annule les occurrences attendues à partir d'une date, et seulement elles" do
    visits = series_for(freq: "weekly", until_date: "2026-11-23")
    visits.first.update!(status: "left")
    expect(described_class.cancel!(visits[3])).to eq(5)
    expect(visits.map { |v| v.reload.status }).to eq(%w[left expected expected cancelled cancelled cancelled cancelled cancelled])
    expect(visits.last.visit_visitors.first.status).to eq("cancelled")
  end

  it "décrit la série dans le .ics (RRULE) et fait valoir le QR de l'invitation jusqu'à la fin de la série" do
    visits = series_for(freq: "daily", until_date: "2026-10-16", weekdays_only: true)
    rrule = VisitCalendar.ics(visits.first)[/^RRULE:(.+)\r$/, 1].split(";").sort
    expect(rrule).to eq(%w[BYDAY=MO,TU,WE,TH,FR FREQ=DAILY INTERVAL=1 UNTIL=20261016T215959Z])
    token = QrToken.arrival(visits.first.visit_visitors.first, origin: "invitation")
    expect(QrToken.verify!(token, :arrival).expires_at.to_date).to eq(Date.new(2026, 10, 17))
  end
end
