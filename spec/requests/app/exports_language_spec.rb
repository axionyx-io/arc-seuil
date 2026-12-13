# frozen_string_literal: true

require "rails_helper"
require "csv"

# Exigences couvertes : STA-03, STA-05, ADM-10, RGPD-02. Observations d'Axionyx du 28/11 (décisions d'Axionyx
# 20h4x, lot « petits correctifs d'écran/export ») : heures des intervenants au point décimal (0.6) avec « ; » →
# Excel FR/DE les lit mal ; statistiques sans colonne hôte ni entité (l'écran a « Par hôte ») ; nom du fichier
# d'export du journal à l'heure UTC (journal-…-1851 pour 19h51 à Zurich).
RSpec.describe "Exports : langue, colonnes et heure du site", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:host) { User.find_by!(login: "d.favre") }

  def csv(body) = CSV.parse(body.delete_prefix("﻿"), col_sep: ";")

  before do
    map_groups!(acme)
    %w[b.keller d.favre].each { |login| sign_in(login) && delete("/app/session") }
    with_tenant(acme) do
      acme.update!(contractor_company_stats: true)
      VisitorType.install_defaults!
      type = VisitorType.find_by!(key: "contractor")
      visitor = create(:visitor, last_name: "Meitner", company: "Atome SA")
      arrived = 2.days.ago
      visit = create(:visit, site: site, visitor_type: type, host_user: host, scheduled_at: arrived, status: "left")
      create(:visit_visitor, visit: visit, visitor: visitor)
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: arrived, left_at: arrived + 37.minutes, departure_origin: "desk")
    end
    sign_in("b.keller")
  end

  it "heures des intervenants à la décimale de la langue (virgule en français et en allemand, point en anglais)" do
    { "fr" => "0,6", "de" => "0,6", "en" => "0.6" }.each do |locale, hours|
      get "/app/statistics/contractors.csv", params: { range: "7d", locale: locale }
      expect(csv(response.body).drop(1).map { |r| r[4] }).to eq([ hours ]), locale
    end
  end

  it "statistiques avec les colonnes hôte et entité" do
    get "/app/statistics.csv", params: { range: "7d", locale: "fr" }
    rows = csv(response.body)
    expect(rows.first.first(5)).to eq([ "Jour", "Site", "Type de visiteur", "Hôte", "Entité" ])
    expect(rows.drop(1).map { |r| r[1, 4] }).to include([ "Siège", "Intervenant", "David Favre", "Acme SA" ])
  end

  it "nom du fichier d'export du journal à l'heure du site" do
    get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601 }
    local = Time.current.in_time_zone("Europe/Zurich").strftime("journal-%Y%m%d-%H%M.csv")
    expect(response.headers["Content-Disposition"]).to include(local)
    expect(local).not_to eq(Time.current.utc.strftime("journal-%Y%m%d-%H%M.csv")) # :midday : 12 h à Zurich, 11 h ou 10 h UTC
  end
end
