# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-04 (heures d'affluence et durée moyenne des visites) : arrivées par heure du SITE, heure de
# pointe, durée moyenne des visites terminées, la même avant et après l'agrégat de la nuit, visite à cheval sur minuit
# comptée au jour de l'arrivée, jours agrégés avant STA-04 repris sans perdre de compteur ; aucune donnée personnelle.
RSpec.describe "Statistiques : affluence et durée moyenne (STA-04)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme, globex ], time_zone: "America/New_York") }
  let(:host) { create(:user, name: "David Favre") }
  let(:day) { 3.days.ago.in_time_zone(hall.zone).to_date }

  def at(date, hour, min = 0) = hall.zone.local(date.year, date.month, date.day, hour, min)

  def stay(tenant, arrived_at, minutes, origin: nil)
    with_tenant(tenant) do
      type = VisitorType.find_by(key: "visitor") || VisitorType.install_defaults!.first
      visitor = create(:visitor, last_name: "Curie")
      visit = create(:visit, site: hall, visitor_type: type, host_user: host, scheduled_at: arrived_at, status: minutes ? "left" : "arrived")
      create(:visit_visitor, visit: visit, visitor: visitor)
      create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: arrived_at, left_at: minutes && arrived_at + minutes.minutes,
                        departure_origin: minutes && (origin || "desk"))
    end
  end

  def report = response.parsed_body

  before do
    map_groups!(acme)
    stay(acme, at(day, 9, 15), 90)
    stay(acme, at(day, 14, 5), 30)
    stay(acme, at(day, 14, 40), nil) # parti sans pointer : compte dans l'affluence, pas dans la durée
    stay(acme, at(day, 23, 30), 75) # à cheval sur minuit : jour et heure de l'arrivée
    stay(globex, at(day, 9, 0), 600)
    stay(acme, at(day, 16, 0), 480, origin: "auto") # départ automatique (REC-08) : affluence oui, durée non
  end

  it "compte les arrivées par heure du site, l'heure de pointe et la durée moyenne, avant et après l'agrégat de la nuit" do
    sign_in("b.keller")
    get "/app/statistics", params: { range: "7d" }, as: :json
    live = report.slice("by_hour", "peak_hour", "average_stay_min", "hours_coverage")
    expect(live["by_hour"].each_with_index.select { |count, _| count.positive? }.map(&:reverse)).to eq([ [ 9, 1 ], [ 14, 2 ], [ 16, 1 ], [ 23, 1 ] ])
    expect(live).to include("peak_hour" => 14, "average_stay_min" => 65, "hours_coverage" => 1.0) # (90 + 30 + 75) / 3
    with_tenant(acme) { Statistics.store!(day) }
    get "/app/statistics", params: { range: "7d" }, as: :json
    expect(report.slice(*live.keys)).to eq(live)
    expect(with_tenant(acme) { DailyStat.sum(:stays) }).to eq(3)
    expect(response.body).not_to include("Curie")
  end

  it "reprend les heures d'un jour agrégé avant STA-04, et dit la part inconnue quand les passages sont déjà purgés" do
    other = day - 2
    stay(acme, at(other, 10), 20)
    with_tenant(acme) do
      [ day, other ].each { |d| Statistics.store!(d) }
      DailyStat.update_all(arrivals_by_hour: nil, stay_minutes: 0, stays: 0) # rubocop:disable Rails/SkipsModelValidations
      CheckIn.where(arrived_at: at(other, 0)..at(other, 23, 59)).delete_all # purge passée sur ce jour-là
      expect(Statistics.backfill_hours!).to eq(2)
      expect(DailyStat.where(day: other).pluck(:arrivals_by_hour, :arrivals)).to eq([ [ [], 1 ] ]) # compteur gardé, heures inconnues
      expect(Statistics.backfill_hours!).to eq(0) # jamais retenté
    end
    sign_in("b.keller")
    get "/app/statistics", params: { range: "7d" }, as: :json
    expect(report["totals"]["arrivals"]).to eq(6)
    expect(report).to include("peak_hour" => 14, "average_stay_min" => 65, "hours_coverage" => 0.833)
  end

  it "exporte durée cumulée et nombre de visites terminées dans le CSV des agrégats" do
    sign_in("b.keller")
    get "/app/statistics.csv", params: { range: "7d" }
    header, line = CSV.parse(response.body.dup.force_encoding("UTF-8").delete_prefix(SafeCsv::BOM), col_sep: ";")
    expect(header.last(2)).to eq([ "Durée cumulée des visites terminées (min)", "Visites terminées" ])
    expect(line.last(2)).to eq(%w[195 3])
  end
end
