# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-01 (tableau de bord : visites par période, site, type, hôte), STA-02 (taux de pré-annonce et
# de signature du règlement), STA-03 (filtres de période 7 j, 30 j, 6 mois, personnalisée ; export CSV sans ligne
# nominative), RGPD-02 (agrégats qui survivent à la purge des visites) ; entité seule ; administrateur seulement (§4.1).
RSpec.describe "Statistiques (STA-01 à 03)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme, globex ]) }
  let(:host) { create(:user, name: "David Favre") }

  def arrival(tenant, at:, announced: true, origin: "kiosk", signed: false)
    with_tenant(tenant) do
      type = VisitorType.find_by(key: "visitor") || VisitorType.install_defaults!.first
      visitor = create(:visitor, last_name: "Curie")
      visit = create(:visit, site: hall, visitor_type: type, host_user: host, scheduled_at: at, status: "left",
                             created_by: announced ? host : nil)
      create(:visit_visitor, visit: visit, visitor: visitor)
      check_in = create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: at, origin: origin)
      create(:signature, visitor: visitor, check_in: check_in, policy: create(:policy), signed_at: at, expires_at: at + 1.year) if signed
      visit
    end
  end

  before { map_groups!(acme) }

  it "compte les visites, arrivées et taux de la période (STA-01, STA-02), jamais celles de Globex" do
    arrival(acme, at: 3.days.ago, signed: true)
    arrival(acme, at: 3.days.ago, announced: false, origin: "desk")
    arrival(acme, at: 1.hour.ago, signed: true)
    arrival(globex, at: 3.days.ago)
    with_tenant(acme) { Statistics.store!(3.days.ago.to_date) }
    sign_in("b.keller")
    get "/app/statistics", params: { range: "7d" }, as: :json
    body = response.parsed_body
    expect(body["totals"]).to include("visits" => 3, "arrivals" => 3, "announced_arrivals" => 2, "kiosk_arrivals" => 2, "desk_arrivals" => 1)
    expect(body["rates"]).to include("preannounce" => 0.667, "signature" => 0.667)
    expect(body["by_day"].size).to eq(7)
    expect(body["by_host"].first).to include("name" => "David Favre", "visits" => 3)
    expect(response.body).not_to include("Curie")
  end

  it "filtre sur 7 jours, 30 jours, 6 mois ou une période personnalisée, et exporte cette période en CSV (STA-03)" do
    arrival(acme, at: 20.days.ago)
    arrival(acme, at: 100.days.ago)
    sign_in("b.keller")
    { "7d" => [ 7, 0 ], "30d" => [ 30, 1 ], "6m" => [ 183, 2 ] }.each do |range, (days, visits)|
      get "/app/statistics", params: { range: range }, as: :json
      expect([ response.parsed_body["by_day"].size, response.parsed_body.dig("totals", "visits") ]).to eq([ days, visits ]), range
    end
    get "/app/statistics", params: { from: 101.days.ago.to_date.iso8601, to: 99.days.ago.to_date.iso8601 }, as: :json
    expect(response.parsed_body).to include("from" => 101.days.ago.to_date.iso8601, "to" => 99.days.ago.to_date.iso8601)
    expect([ response.parsed_body["by_day"].size, response.parsed_body.dig("totals", "visits") ]).to eq([ 3, 1 ])
    get "/app/statistics.csv", params: { from: 101.days.ago.to_date.iso8601, to: 99.days.ago.to_date.iso8601 }
    expect(response.body.lines.size).to eq(2) # en-tête + le jour de la visite
    expect(response.body).to include(100.days.ago.to_date.iso8601)
  end

  it "garde les statistiques d'un jour après la purge de ses visites (RGPD-02)" do
    visit = arrival(acme, at: 400.days.ago)
    with_tenant(acme) do
      RetentionPurgeJob.perform_now(acme)
      expect(Visit.exists?(visit.id)).to be(false)
      expect(DailyStat.where(day: 400.days.ago.to_date).sum(:arrivals)).to eq(1)
    end
  end

  it "exporte les agrégats en CSV sans aucun nom, refuse une période invalide, et réserve l'écran à l'administrateur" do
    arrival(acme, at: 2.days.ago)
    sign_in("b.keller")
    get "/app/statistics.csv", params: { from: 7.days.ago.to_date.iso8601, to: Date.current.iso8601 }
    expect(response.media_type).to eq("text/csv")
    expect(response.body).to include("Jour", "Hall", "Absents")
    # Aucun visiteur nommé ; l'hôte (un employé, déjà nommé à l'écran « Par hôte ») a sa colonne depuis la décision
    # d'Axionyx du 28/11, comme l'entité.
    expect(response.body).not_to include("Curie")
    expect(response.body).to include("David Favre")
    widths = CSV.parse(response.body.sub(/\A\xEF\xBB\xBF/, ""), col_sep: response.body.include?(";") ? ";" : ",").map(&:size).uniq
    expect(widths).to eq([ 5 + DailyStat::COUNTERS.size ]) # en-tête et lignes alignés (compteur « absents », T6 ; hôte et entité)
    get "/app/statistics", params: { from: 3.years.ago.to_date.iso8601, to: Date.current.iso8601 }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    delete "/app/session"
    sign_in("a.martin")
    get "/app/statistics", as: :json
    expect(response).to have_http_status(:forbidden)
  end
end
