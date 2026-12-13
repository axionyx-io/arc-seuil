# frozen_string_literal: true

require "rails_helper"

# Registre du site (REC-01) : rôles, accueil commun (Q-L2-1), filtres, pagination.
RSpec.describe "Registre d'un site (REC-01)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:host_user) { User.find_by(login: "d.favre") || create(:user, login: "hote.registre", name: "Hôte Registre") }

  def share!(tenant)
    site_tenant = hall.site_tenant_for(tenant)
    site_tenant.update!(settings: site_tenant.site_settings.merge(shared_registry: true).to_h)
  end

  def visit_for(tenant, name, status: "expected", at: Time.current)
    with_tenant(tenant) do
      visit = create(:visit, site: hall, scheduled_at: at, status: status, host_user: host_user)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "V", last_name: name), status: status)
    end
  end

  before do
    map_groups!(acme)
    visit_for(acme, "AcmeAttendu")
    visit_for(acme, "AcmeParti", status: "left")
    visit_for(globex, "GlobexHall")
  end

  it "montre à la réception les visites du jour de son entité, avec les heures du site" do
    sign_in("a.martin")
    get "/app/registry", params: { site: hall.public_id }, as: :json
    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body["rows"].pluck("visitor")).to contain_exactly("V AcmeAttendu", "V AcmeParti")
    expect(body["rows"].pluck("tenant").uniq).to eq([ "Acme SA" ])
    expect(body["rows"].first["visit_id"]).to be_present
    expect(body["site"]["time_zone"]).to eq(hall.time_zone)
    expect(response.body).not_to include("Globex")
  end

  it "ajoute Globex sur l'accueil commun quand les deux entités partagent leur registre (Q-L2-1)" do
    share!(acme)
    share!(globex)
    sign_in("a.martin")
    get "/app/registry", params: { site: hall.public_id }, as: :json
    rows = response.parsed_body["rows"]
    expect(rows.pluck("visitor")).to include("V GlobexHall")
    expect(rows.find { |r| r["tenant"] == "Globex SA" }["visit_id"]).to be_nil
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("cross_tenant.read")
  end

  it "filtre par statut, par entité et par hôte, et ignore un statut inconnu" do
    share!(acme)
    share!(globex)
    sign_in("a.martin")
    get "/app/registry", params: { site: hall.public_id, status: "left" }, as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "V AcmeParti" ])
    get "/app/registry", params: { site: hall.public_id, tenant: "Globex SA" }, as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "V GlobexHall" ])
    get "/app/registry", params: { site: hall.public_id, host: "Personne" }, as: :json
    expect(response.parsed_body["rows"]).to eq([])
    get "/app/registry", params: { site: hall.public_id, status: "drop table" }, as: :json
    expect(response.parsed_body["total"]).to eq(3)
  end

  it "lit une autre date dans le fuseau du site et pagine par 50" do
    tomorrow = Time.current.in_time_zone(hall.zone).to_date + 1
    51.times { |i| visit_for(acme, "Demain#{i}", at: tomorrow.in_time_zone(hall.zone).change(hour: 9)) }
    sign_in("a.martin")
    get "/app/registry", params: { site: hall.public_id, date: tomorrow.iso8601 }, as: :json
    expect(response.parsed_body).to include("total" => 51, "more" => true, "date" => tomorrow.iso8601)
    expect(response.parsed_body["rows"].size).to eq(50)
    get "/app/registry", params: { site: hall.public_id, date: tomorrow.iso8601, page: 2 }, as: :json
    expect(response.parsed_body["rows"].size).to eq(1)
  end

  it "borne les dates (G5 PC1) : Globex à 7 jours au plus, l'entité à un an au plus, 20 pages au plus" do
    share!(acme)
    share!(globex)
    old = Time.current.in_time_zone(hall.zone).to_date - 8
    visit_for(acme, "AcmeAncien", at: old.in_time_zone(hall.zone).change(hour: 9))
    visit_for(globex, "GlobexAncien", at: old.in_time_zone(hall.zone).change(hour: 9))
    sign_in("a.martin")
    get "/app/registry", params: { site: hall.public_id, date: old.iso8601 }, as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "V AcmeAncien" ])
    expect(response.parsed_body["shared_hidden"]).to be(true)
    get "/app/registry", params: { site: hall.public_id, date: (old - 400).iso8601 }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    get "/app/registry", params: { site: hall.public_id, page: 999 }, as: :json
    expect(response.parsed_body["page"]).to eq(20)
  end

  it "refuse l'hôte (403) et un site que l'entité ne dessert pas (404)" do
    sign_in("d.favre")
    get "/app/registry", as: :json
    expect(response).to have_http_status(:forbidden)
    delete "/app/session"
    sign_in("a.martin")
    globex_site = create(:site, tenants: [ globex ])
    get "/app/registry", params: { site: globex_site.public_id }, as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "ouvre à la sécurité le registre de son entité seulement, même partagé" do
    share!(acme)
    share!(globex)
    sign_in("c.rossi")
    get "/app/registry", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].pluck("tenant").uniq).to eq([ "Acme SA" ])
  end

  it "laisse l'administrateur activer le registre partagé de son entité sur le site" do
    sign_in("b.keller")
    allow(PresenceChannel).to receive(:reauthorize_site!)
    patch "/app/admin/sites/#{hall.public_id}", params: { settings: { shared_registry: true } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(hall.site_tenant_for(acme).reload.site_settings.shared_registry).to be(true)
    expect(hall.site_tenant_for(globex).reload.site_settings.shared_registry).to be(false)
    expect(PresenceChannel).to have_received(:reauthorize_site!).with(hall) # abonnés revérifiés (G5 PC1)
  end
end
