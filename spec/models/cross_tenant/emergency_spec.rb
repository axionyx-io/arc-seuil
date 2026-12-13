# frozen_string_literal: true

require "rails_helper"

# Liste d'urgence et évacuation d'un site partagé (URG-01, URG-02, URG-04, Q-L2-2) ; tests négatifs du plan §4.5.
RSpec.describe CrossTenant::Emergency, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:acme_only) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  def staff(tenant, role)
    create(:user).tap { |u| with_tenant(tenant) { create(:role_assignment, user: u, role: Role.built_in.find_by!(key: role)) } }
  end

  def context(tenant, role = "security") = AuthContext.new(staff(tenant, role), tenant)

  def present!(tenant, site, name, left: nil)
    with_tenant(tenant) do
      create(:check_in, visit: create(:visit, site: site), site: site, arrived_at: 2.hours.ago, left_at: left,
                        visitor: create(:visitor, first_name: "V", last_name: name))
    end
  end

  before do
    present!(acme, hall, "AcmeHall")
    present!(globex, hall, "GlobexHall")
    present!(acme, acme_only, "AcmeSiege")
  end

  it "hors évacuation, limite la liste à l'entité courante, sans journal inter-entités" do
    names = described_class.roster(hall, context(acme)).map(&:visitor_name)
    expect(names).to eq([ "V AcmeHall" ])
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).not_to include("cross_tenant.read")
  end

  it "pendant une évacuation lancée par Globex, montre à Acme tout le site (jamais un autre site) et journalise" do
    evacuation, created = described_class.start!(hall, context(globex), drill: true)
    expect(created).to be(true)
    names = described_class.roster(hall, context(acme)).map(&:visitor_name)
    expect(names).to contain_exactly("V AcmeHall", "V GlobexHall")
    expect(names).not_to include("V AcmeSiege")
    read = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "cross_tenant.read" }
    expect(read.after_data).to include("scope" => "emergency")
    expect(described_class.find(evacuation.public_id, context(acme))).to eq(evacuation)
  end

  it "compte comme sortie une personne partie depuis le début de l'évacuation, et ignore les départs antérieurs" do
    described_class.start!(hall, context(acme), drill: false)
    present!(acme, hall, "PartiAvant", left: 1.hour.ago)
    gone = present!(acme, hall, "PartiPendant")
    gone.update!(left_at: Time.current)
    rows = described_class.roster(hall, context(acme))
    expect(rows.map(&:visitor_name)).not_to include("V PartiAvant")
    expect(rows.find { |r| r.visitor_name == "V PartiPendant" }.left_at).to be_present
  end

  it "n'ouvre qu'une évacuation par site, même pour deux déclenchements simultanés de deux entités" do
    results = [ Thread.new { described_class.start!(hall, context(acme), drill: true) },
                Thread.new { described_class.start!(hall, context(globex), drill: false) } ].map(&:value)
    expect(results.map(&:last).count(true)).to eq(1)
    expect(results.map(&:first).map(&:id).uniq.size).to eq(1)
    expect(ActsAsTenant.without_tenant { Evacuation.where(site: hall, ended_at: nil).count }).to eq(1)
  end

  it "termine l'évacuation avec un rapport en compteurs, et en permet une nouvelle ensuite" do
    evacuation, = described_class.start!(hall, context(acme), drill: true)
    ended = described_class.end!(evacuation, context(globex))
    expect(ended.report).to include("people" => 2, "safe" => 0, "left" => 0, "ended_by_tenant" => globex.public_id)
    expect(described_class.ongoing(hall)).to be_nil
    expect(described_class.start!(hall, context(acme), drill: false).last).to be(true)
  end

  it "refuse un site non desservi, l'hôte, et une évacuation d'un autre site (§4.5)" do
    initech = create(:tenant, slug: "initech", name: "Initech")
    elsewhere = create(:site, tenants: [ initech ])
    evacuation, = described_class.start!(elsewhere, AuthContext.new(staff(initech, "security"), initech), drill: true)
    expect(described_class.allowed?(elsewhere, context(acme))).to be(false)
    expect(described_class.find(evacuation.public_id, context(acme))).to be_nil
    expect(described_class.allowed?(hall, context(acme, "host"))).to be(false)
  end

  it "n'appelle aucun adaptateur extérieur, exercice ou réelle (URG-04 : un exercice ne déclenche rien d'autre)" do
    allow(Seuil::Adapters).to receive(:for).and_call_original
    [ true, false ].each do |drill|
      evacuation, = described_class.start!(hall, context(acme), drill: drill)
      described_class.roster(hall, context(acme))
      described_class.end!(evacuation, context(acme))
    end
    expect(Seuil::Adapters).not_to have_received(:for)
  end
end
