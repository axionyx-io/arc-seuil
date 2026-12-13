# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-02, INT-03, REC-05
# Simulation démo, consigne d'Axionyx du 27/11 : la panne simulée n'existe qu'en mode démonstration (SEUIL_DEMO_MODE=1 et
# entités fictives). Une production sans ce mode la refuse, et une panne restée inscrite dans les réglages n'y a aucun
# effet ; elle ne touche jamais un contrôle d'accès réel.
RSpec.describe DemoOutage do
  let(:acme) { create(:tenant, :acme) }

  before { Seuil::Demo.reset! }
  after { Seuil::Demo.reset! }

  it "est refusée en production sans le mode démonstration, et une panne inscrite n'y a aucun effet" do
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Seuil::Demo).to receive(:enabled?).and_return(false)
    expect { described_class.set!(acme, "access_control", down: true) }.to raise_error(described_class::Refused)
    acme.update!(settings: { "demo_outages" => { "access_control" => true, "messaging" => true } })
    expect(described_class.state(acme)).to eq("access_control" => false, "messaging" => false)
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).not_to include("demo.outage_started")
  end

  it "est refusée en mode démonstration si une entité réelle existe" do
    acme
    create(:tenant, slug: "reelle", name: "Entreprise réelle SA")
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    expect { described_class.set!(acme, "access_control", down: true) }.to raise_error(described_class::Refused)
  end

  it "ne coupe jamais un contrôle d'accès réel, même en démonstration" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    with_tenant(acme) { described_class.set!(acme, "access_control", down: true) }
    badge = instance_double(Badge, tenant: acme)
    expect(described_class.access_control_down?(badge, Seuil::Adapters::AccessControl::Fake.new)).to be(true)
    real = instance_double(Seuil::Adapters::AccessControl::Base, simulated?: false)
    expect(described_class.access_control_down?(badge, real)).to be(false)
  end

  it "refuse un réglage de panne mal formé" do
    acme.settings = { "demo_outages" => { "directory" => true } }
    expect(acme).not_to be_valid
    acme.settings = { "demo_outages" => { "access_control" => "oui" } }
    expect(acme).not_to be_valid
  end
end
