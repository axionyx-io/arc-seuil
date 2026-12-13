# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-05 (heures de présence des intervenants par entreprise, exportables) : agrégat quotidien
# sans nom de personne, qui survit à la purge des visites ; entreprise jamais agrégée par défaut, chiffrée et purgée avec
# les passages si l'entité l'active (RGPD-01, RGPD-04) ; regroupement sans casse ni espaces, présence en cours ou
# close par le départ automatique comptée à part, export CSV sans nom de personne et journalisé, entité et site seuls, administrateur seulement.
RSpec.describe "Statistiques : heures des intervenants (STA-05)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme, globex ]) }
  let(:annex) { create(:site, name: "Annexe", tenants: [ acme ]) }
  let(:host) { create(:user, name: "David Favre") }

  def stay(tenant, company:, minutes:, site: hall, last_name: "Meitner", days_ago: 2, key: "contractor", origin: nil)
    with_tenant(tenant) do
      VisitorType.install_defaults! if VisitorType.none?
      type = VisitorType.find_by!(key: key)
      visitor = create(:visitor, last_name: last_name, company: company)
      arrived = days_ago.days.ago
      visit = create(:visit, site: site, visitor_type: type, host_user: host, scheduled_at: arrived, status: "left")
      create(:visit_visitor, visit: visit, visitor: visitor)
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: arrived, left_at: minutes && arrived + minutes.minutes,
                        departure_origin: minutes && (origin || "desk"))
    end
  end

  def companies = response.parsed_body["companies"]

  before do
    map_groups!(acme)
    stay(acme, company: "Atome SA", minutes: 240)
    stay(acme, company: " atome  sa ", minutes: 90, last_name: "Bohr", days_ago: 1)
    stay(acme, company: "Radium SA", minutes: nil) # encore sur site : en cours, sans heures
    stay(acme, company: "Radium SA", minutes: 480, last_name: "Joliot", origin: "auto") # départ automatique : heure non observée
    stay(acme, company: "Atome SA", minutes: 60, site: annex)
    stay(acme, company: "Visiteur SA", minutes: 600, key: "visitor") # pas un intervenant
    stay(globex, company: "Globex Services", minutes: 300)
  end

  it "cumule les heures par entreprise sans tenir compte de la casse, compte à part les présences en cours" do
    sign_in("b.keller")
    get "/app/statistics/contractors", params: { range: "7d" }, as: :json
    expect(companies.map { |c| c.slice("company", "visits", "people", "days", "hours", "open") }).to eq(
      [ { "company" => "Atome SA", "visits" => 3, "people" => 3, "days" => 2, "hours" => 6.5, "open" => 0 },
        { "company" => "Radium SA", "visits" => 2, "people" => 2, "days" => 1, "hours" => 0.0, "open" => 2 } ]
    )
    expect(response.parsed_body["total_hours"]).to eq(6.5)
    expect(response.body).not_to include("Meitner", "Bohr", "Joliot", "Globex", "Visiteur SA")
    get "/app/statistics/contractors", params: { range: "7d", site: annex.public_id }, as: :json
    expect(companies.map { |c| c.values_at("company", "hours") }).to eq([ [ "Atome SA", 1.0 ] ])
  end

  it "exporte entreprise × jour en CSV, sans nom de personne, et journalise l'export" do
    sign_in("b.keller")
    get "/app/statistics/contractors.csv", params: { range: "7d" }
    expect([ response.media_type, response.headers["Cache-Control"] ]).to eq([ "text/csv", "no-store" ])
    rows = CSV.parse(response.body.dup.force_encoding("UTF-8").delete_prefix(SafeCsv::BOM), col_sep: ";")
    expect(rows.first).to eq([ "Entreprise", "Jour", "Passages", "Personnes", "Heures", "Sans départ pointé" ])
    expect(rows.drop(1).map { |r| [ r[0], r[2], r[4], r[5] ] }).to contain_exactly(
      [ "Atome SA", "2", "5,0", "0" ], [ "atome  sa".squish, "1", "1,5", "0" ], [ "Radium SA", "2", "0,0", "2" ] # décimale française
    )
    expect(response.body).not_to include("Meitner", "Bohr")
    expect(CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "export.created" }.map { |e| JSON.parse(e.after)["type"] })
      .to include("contractor_hours")
  end

  # Purge des visites (règle à 30 jours, le minimum) : les heures survivent, l'entreprise jamais au-delà des passages.
  def purge_scenario(keep_companies:)
    with_tenant(acme) { acme.update!(contractor_company_stats: keep_companies) }
    stay(acme, company: "Atome SA", minutes: 150, last_name: "Curie", days_ago: 36)
    stay(acme, company: "Radium SA", minutes: 45, last_name: "Joliot", days_ago: 35)
    period = { from: 40.days.ago.to_date.iso8601, to: Date.current.iso8601 }
    sign_in("b.keller")
    get "/app/statistics/contractors", params: period, as: :json
    before = response.parsed_body
    expect(before["companies"].map { |c| c.values_at("company", "hours") }).to eq([ [ "Atome SA", 9.0 ], [ "Radium SA", 0.8 ] ])
    with_tenant(acme) do
      RetentionRule.install_defaults!(acme)
      RetentionRule.find_by!(data_type: "visits").update!(days: 30)
      Statistics.catch_up!
      ContractorHours.catch_up!
      yield ContractorStat.where(day: ...30.days.ago.to_date).to_a # agrégat de la nuit, avant la purge
    end
    RetentionPurgeJob.perform_now(acme)
    with_tenant(acme) do
      expect(CheckIn.where(arrived_at: ...30.days.ago).count).to eq(0) # passages effacés
      old = ContractorStat.where(day: ...30.days.ago.to_date)
      expect([ old.sum(:minutes), old.where.not(company: nil).count ]).to eq([ 195, 0 ]) # heures gardées, entreprise jamais
      expect(ContractorStat.column_names).to match_array(%w[id tenant_id site_id day visitor_type_id company stays people minutes open created_at updated_at])
    end
    get "/app/statistics/contractors", params: period, as: :json
    after = response.parsed_body
    expect(after["total_hours"]).to eq(before["total_hours"])
    expect(after["companies"].map { |c| c.values_at("company", "hours") }).to eq([ [ "Atome SA", 6.5 ], [ nil, 3.3 ], [ "Radium SA", 0.0 ] ])
    expect(response.body).not_to include("Curie", "Joliot")
  end

  it "par défaut, n'agrège aucune entreprise : détail par entreprise à la volée, totaux seuls après la purge" do
    purge_scenario(keep_companies: false) do |stored|
      expect(stored.map(&:company).uniq).to eq([ nil ])
      expect(stored.sum(&:minutes)).to eq(195)
    end
  end

  it "réglage activé : entreprise chiffrée dans l'agrégat, effacée avec les passages à la purge" do
    purge_scenario(keep_companies: true) do |stored|
      expect(stored.map(&:company)).to contain_exactly("Atome SA", "Radium SA")
      raw = ContractorStat.connection.select_values("SELECT company FROM contractor_stats WHERE tenant_id = #{acme.id}")
      expect(raw.join).not_to include("Atome", "Radium") # chiffrée en base
    end
  end

  it "désactiver le réglage efface les entreprises déjà gardées, et le journalise" do
    with_tenant(acme) do
      acme.update!(contractor_company_stats: true)
      ContractorHours.store!(2.days.ago.to_date)
      expect(ContractorStat.where.not(company: nil).count).to be_positive
    end
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { contractor_company_stats: false } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("tenant", "contractor_company_stats")).to be(false)
    with_tenant(acme) { expect(ContractorStat.where.not(company: nil).count).to eq(0) }
    event = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "tenant.updated" }.last
    expect(JSON.parse(event.after)["fields"]).to include("contractor_company_stats")
  end

  it "réserve les heures des intervenants à qui lit les statistiques" do
    sign_in("a.martin")
    get "/app/statistics/contractors", params: { range: "7d" }, as: :json
    expect(response.status).to be_in([ 403, 404 ])
  end

  it "refuse une période invalide" do
    sign_in("b.keller")
    get "/app/statistics/contractors", params: { from: "2026-01-10", to: "2026-01-01" }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
  end
end
