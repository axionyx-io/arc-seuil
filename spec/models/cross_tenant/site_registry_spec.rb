# frozen_string_literal: true

require "rails_helper"

# Registre d'un site partagé (REC-01, Q-L2-1) : lectures inter-entités limitées aux entités qui partagent leur
# registre, jamais un autre site, toujours journalisées (plan du lot 2, §4.5).
RSpec.describe CrossTenant::SiteRegistry, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:acme_only) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:reception) { create(:user, login: "reception.hall") }
  let(:security) { create(:user, login: "securite.acme") }
  let(:host) { create(:user, login: "hote.acme") }
  let(:today) { Time.current.in_time_zone(hall.zone).to_date }

  def context(user) = AuthContext.new(user, acme)

  def share!(tenant, site = hall)
    site_tenant = site.site_tenant_for(tenant)
    site_tenant.update!(settings: site_tenant.site_settings.merge(shared_registry: true).to_h)
  end

  def visit_on(site, purpose)
    visit = create(:visit, site: site, purpose: purpose, scheduled_at: Time.current)
    create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: purpose))
  end

  def names(user) = described_class.rows(hall.reload, context(user), on: today).map(&:visitor_name)

  before do
    with_tenant(acme) do
      { reception => "reception", security => "security", host => "host" }.each do |user, key|
        create(:role_assignment, user: user, role: Role.built_in.find_by!(key: key))
      end
      visit_on(hall, "AcmeHall")
      visit_on(acme_only, "AcmeSiege")
    end
    with_tenant(globex) { visit_on(hall, "GlobexHall") }
  end

  it "limite le registre à l'entité courante tant que le registre partagé n'est pas activé des deux côtés" do
    expect(names(reception).size).to eq(1)
    expect(names(reception).first).to end_with("AcmeHall")
    share!(acme)
    expect(names(reception).join).not_to include("GlobexHall")
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).not_to include("cross_tenant.read")
  end

  it "ouvre à la réception les visites de Globex quand les deux entités partagent, et journalise sans nom" do
    share!(acme)
    share!(globex)
    rows = described_class.rows(hall.reload, context(reception), on: today)
    expect(rows.map(&:tenant_name)).to contain_exactly("Acme SA", "Globex SA")
    expect(rows.find { |r| r.tenant_name == "Globex SA" }.visit_id).to be_nil
    expect(rows.find { |r| r.tenant_name == "Acme SA" }.visit_id).to be_present
    event = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "cross_tenant.read" }
    expect(event.after_data).to eq("tenants" => [ acme.id, globex.id ], "scope" => "site_registry", "day" => today.iso8601) # jour lu
  end

  it "ne partage jamais avec la sécurité (sans registry.read_site), ni avec l'hôte, ni un autre site" do
    share!(acme)
    share!(globex)
    expect(names(security).join).to include("AcmeHall")
    expect(names(security).join).not_to include("GlobexHall")
    expect(names(host)).to eq([])
    expect(described_class).not_to be_allowed(hall, context(host))
    expect(names(reception).join).not_to include("AcmeSiege")
  end

  it "refuse un site que l'entité courante ne dessert pas" do
    initech = create(:tenant, slug: "initech", name: "Initech")
    elsewhere = create(:site, tenants: [ initech ])
    with_tenant(initech) { visit_on(elsewhere, "Initech") }
    expect(described_class.rows(elsewhere, context(reception), on: today)).to eq([])
  end

  it "ignore une entité désactivée même si elle partageait son registre" do
    share!(acme)
    share!(globex)
    globex.update!(active: false)
    expect(names(reception).join).not_to include("GlobexHall")
  end
end
