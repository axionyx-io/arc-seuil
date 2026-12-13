# frozen_string_literal: true

require "rails_helper"

# « Qui est sur site » (REC-02) : rôles, accueil commun (Q-L2-1), hôte limité à ses visiteurs.
RSpec.describe "Présents d'un site (REC-02)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  def present!(tenant, name, host: create(:user), left: false)
    with_tenant(tenant) do
      visit = create(:visit, site: hall, host_user: host, status: "arrived", scheduled_at: Time.current)
      visitor = create(:visitor, first_name: "V", last_name: name)
      create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: 1.hour.ago, left_at: left ? Time.current : nil)
    end
  end

  def share!(tenant)
    site_tenant = hall.site_tenant_for(tenant)
    site_tenant.update!(settings: site_tenant.site_settings.merge(shared_registry: true).to_h)
  end

  def present_names = response.parsed_body["rows"].pluck("visitor")

  before do
    map_groups!(acme)
    present!(acme, "AcmePresent")
    present!(acme, "AcmeParti", left: true)
    present!(globex, "GlobexPresent")
  end

  it "liste les présents de l'entité (pas les partis) pour la réception, avec l'identifiant du passage" do
    sign_in("a.martin")
    get "/app/presence", params: { site: hall.public_id }, as: :json
    expect(present_names).to eq([ "V AcmePresent" ])
    expect(response.parsed_body["rows"].first["check_in_id"]).to be_present
    expect(response.body).not_to include("Globex")
  end

  it "ajoute les présents de Globex sur l'accueil commun partagé, filtrables, et journalise" do
    share!(acme)
    share!(globex)
    sign_in("a.martin")
    get "/app/presence", params: { site: hall.public_id }, as: :json
    expect(present_names).to contain_exactly("V AcmePresent", "V GlobexPresent")
    expect(response.parsed_body["rows"].find { |r| r["tenant"] == "Globex SA" }["check_in_id"]).to be_nil
    get "/app/presence", params: { site: hall.public_id, tenant: "Globex SA" }, as: :json
    expect(present_names).to eq([ "V GlobexPresent" ])
    expect(response.parsed_body["tenants"]).to contain_exactly("Acme SA", "Globex SA") # le filtre garde les autres choix
    scopes = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "cross_tenant.read" }.map { |e| e.after_data["scope"] }
    expect(scopes.uniq).to eq([ "presence" ])
  end

  it "ne montre à l'hôte que ses propres visiteurs présents" do
    sign_in("d.favre")
    favre = User.find_by!(login: "d.favre")
    present!(acme, "DeFavre", host: favre)
    get "/app/presence", params: { site: hall.public_id }, as: :json
    expect(present_names).to eq([ "V DeFavre" ])
  end

  it "refuse un site que l'entité ne dessert pas (404)" do
    sign_in("a.martin")
    get "/app/presence", params: { site: create(:site, tenants: [ globex ]).public_id }, as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "rafraîchit la vue : une arrivée ou un départ au poste diffuse un signal sur le flux de l'entité", type: :channel do
    check_in = with_tenant(acme) { CheckIn.joins(:visitor).where(left_at: nil).first }
    expect { with_tenant(acme) { ArrivalRecorder.after_departure!(check_in) } }
      .to have_broadcasted_to(PresenceChannel.stream_for_tenant(hall, acme.id)).with(type: "changed")
  end
end
