# frozen_string_literal: true

require "rails_helper"

# Évacuation au back-office (URG-01, URG-02, URG-04) : rôles §4.1, accueil commun (Q-L2-2), isolation.
RSpec.describe "Évacuation et liste d'urgence (URG-01, 02, 04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  def actions(tenant) = CrossTenant::AuditTrail.events_for(tenant).map(&:action)

  before do
    map_groups!(acme)
    map_groups!(globex)
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, last_name: "AcmeVisiteur")) }
    with_tenant(globex) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, last_name: "GlobexVisiteur")) }
  end

  it "laisse la sécurité d'Acme lancer un exercice, refuse un second déclenchement, et Globex le voit et le termine" do
    sign_in("c.rossi")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    expect(response).to have_http_status(:created)
    id = response.parsed_body.dig("evacuation", "public_id")
    expect(response.parsed_body["evacuation"]).to include("drill" => true, "tenant_name" => "Acme SA")
    post "/app/evacuations", params: { site: hall.public_id, drill: false }, as: :json
    expect([ response.status, response.parsed_body.dig("evacuation", "public_id") ]).to eq([ 409, id ])
    delete "/app/session"

    sign_in("h.rochat", slug: "globex")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body.dig("evacuation", "public_id")).to eq(id)
    expect(response.parsed_body["rows"].map { |r| r["visitor"] }.join).to include("AcmeVisiteur", "GlobexVisiteur")
    patch "/app/evacuations/#{id}/end", as: :json
    expect(response.parsed_body.dig("evacuation", "ended_at")).to be_present
    expect(actions(acme)).to include("evacuation.started")
    expect(actions(globex)).to include("evacuation.ended", "cross_tenant.read")
  end

  it "refuse l'hôte (403), un site non desservi et une évacuation d'un autre site (404)" do
    sign_in("d.favre")
    post "/app/evacuations", params: { site: hall.public_id }, as: :json
    expect(response).to have_http_status(:forbidden)
    get "/app/emergency", as: :json
    expect(response).to have_http_status(:forbidden)
    delete "/app/session"
    sign_in("a.martin")
    globex_site = create(:site, tenants: [ globex ])
    post "/app/evacuations", params: { site: globex_site.public_id }, as: :json
    expect(response).to have_http_status(:not_found)
    other = with_tenant(globex) { create(:evacuation, site: globex_site) }
    patch "/app/evacuations/#{other.public_id}/end", as: :json
    expect(response).to have_http_status(:not_found)
    expect(other.reload.ended_at).to be_nil
  end

  it "laisse l'administrateur de l'entité principale définir les points de rassemblement du bâtiment" do
    site = create(:site, name: "Acme — siège", tenants: [ acme ])
    sign_in("b.keller")
    points = [ { key: "parking", name_i18n: { fr: "Parking nord", de: "Parkplatz Nord" } }, { key: "parc", name_i18n: { fr: "Parc" } } ]
    patch "/app/admin/sites/#{site.public_id}", params: { site: { name: site.name, assembly_points: points } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(site.reload.assembly_point_name("parking", :de)).to eq("Parkplatz Nord")
    patch "/app/admin/sites/#{site.public_id}", params: { site: { name: site.name, assembly_points: [ { key: "Mauvaise clé!", name_i18n: { fr: "x" } } ] } },
                                                as: :json
    expect(response).to have_http_status(:unprocessable_content)
  end
end
