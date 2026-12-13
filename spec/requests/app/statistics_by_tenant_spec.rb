# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-01, §7.5 (tour du CDC du 28/11, lot B) : le tableau de bord ne ventilait pas les visites par
# entité. Ventilation « par entité » dans le périmètre autorisé seulement : les entités où l'utilisateur détient
# stats.read (jamais une autre, même présente sur le site partagé), chacune lue sous SA portée ; une lecture qui inclut
# une autre entité que l'entité courante est journalisée (cross_tenant.read, scope « statistics », sans nom).
RSpec.describe "Statistiques par entité (STA-01)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:initech) { create(:tenant, name: "Initech SA", slug: "initech") }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme, globex, initech ]) }
  let(:annex) { create(:site, name: "Annexe", tenants: [ acme ]) }
  let(:host) { create(:user, name: "David Favre") }
  let(:keller) { User.find_or_create_by!(login: "b.keller") { |u| u.name = "Beat Keller"; u.ad_guid = "7b1f0c1e-0001-4a1a-9a1a-000000000002" } }

  def arrivals(tenant, count, site: hall)
    with_tenant(tenant) do
      type = VisitorType.find_by(key: "visitor") || VisitorType.install_defaults!.first
      count.times do
        visitor = create(:visitor, last_name: "Curie")
        visit = create(:visit, site: site, visitor_type: type, host_user: host, scheduled_at: 2.days.ago, status: "left")
        create(:visit_visitor, visit: visit, visitor: visitor)
        create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 2.days.ago, origin: "kiosk")
      end
    end
  end

  def grant(tenant, key)
    with_tenant(tenant) { create(:role_assignment, user: keller, role: Role.built_in.find_by!(key: key)) }
  end

  def sign_in_to(tenant)
    sign_in("b.keller")
    post "/app/tenant_selections", params: { tenant_id: tenant.public_id }
  end

  before do
    map_groups!(acme)
    hall
    arrivals(acme, 2)
    arrivals(globex, 1)
    arrivals(initech, 5)
  end

  it "ventile par entité les seules entités où l'utilisateur lit les statistiques, et journalise la lecture" do
    grant(globex, "admin")
    grant(initech, "host") # rôle sans stats.read : Initech n'apparaît jamais
    sign_in_to(acme)
    get "/app/statistics", params: { range: "7d" }, as: :json
    body = response.parsed_body
    expect(body["totals"]).to include("visits" => 2) # le reste du tableau reste celui de l'entité courante
    expect(body["by_tenant"]).to eq([
      { "name" => "Acme SA", "current" => true, "visits" => 2, "arrivals" => 2 },
      { "name" => "Globex SA", "current" => false, "visits" => 1, "arrivals" => 1 }
    ])
    expect(response.body).not_to include("Initech", "Curie")
    event = with_tenant(acme) { AuditEvent.where(action: "cross_tenant.read").last }
    expect(JSON.parse(event.after)).to include("tenants" => [ acme.id, globex.id ].sort, "scope" => "statistics", "window_min" => 15) # une ligne par session et période
  end

  it "ne montre que l'entité courante (sans journal inter-entités) quand l'utilisateur n'a de droit que là" do
    sign_in_to(acme)
    get "/app/statistics", params: { range: "7d" }, as: :json
    expect(response.parsed_body["by_tenant"]).to eq([ { "name" => "Acme SA", "current" => true, "visits" => 2, "arrivals" => 2 } ])
    expect(with_tenant(acme) { AuditEvent.where(action: "cross_tenant.read").count }).to eq(0)
  end

  it "suit le filtre de site : une entité absente du site choisi n'est pas ventilée" do
    grant(globex, "admin")
    arrivals(acme, 3, site: annex)
    sign_in_to(acme)
    get "/app/statistics", params: { range: "7d", site: annex.public_id }, as: :json
    expect(response.parsed_body["by_tenant"]).to eq([ { "name" => "Acme SA", "current" => true, "visits" => 3, "arrivals" => 3 } ])
    get "/app/statistics", params: { range: "7d", site: hall.public_id }, as: :json
    expect(response.parsed_body["by_tenant"].pluck("name", "visits")).to eq([ [ "Acme SA", 2 ], [ "Globex SA", 1 ] ])
  end
end
