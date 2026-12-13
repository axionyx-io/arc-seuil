# frozen_string_literal: true

require "rails_helper"

# Connecteur Exos (INT-02) contre le simulateur fourni, sur le CONTRAT SUPPOSÉ (config/exos_contract.yml) : ces tests
# prouvent le respect de ce contrat (authentification, erreurs, reprise, journal), pas le comportement d'Exos réel.
RSpec.describe Seuil::Adapters::AccessControl::Exos, :midday do
  let(:simulator) { Seuil::ExosSimulator.new }
  let(:config) do
    { base_url: "https://exos.test", api_key: "sim-key", username: "svc-seuil", password: "sim-password", tenant_id: "1",
      person_type: "Visitor", timeout: 2, simulator: true }
  end
  let(:adapter) { described_class.new(config: config) }

  before { stub_request(:any, /exos\.test/).to_rack(simulator) }

  it_behaves_like "un adaptateur de contrôle d'accès"
  it_behaves_like "contrat d'interface : verbe HTTP hors liste refusé au chargement", [ :persons, :create ]

  it "se déclare simulation (exos-simulator) quand il vise le simulateur, et le contrat comme non vérifié" do
    expect(adapter).to be_simulated
    expect(adapter.label).to eq("exos-simulator")
    expect(adapter).not_to be_contract_verified
    unverified = described_class.new(config: config.merge(simulator: false))
    expect([ unverified.simulated?, unverified.mode, unverified.label ]).to eq([ false, "unverified", "exos-unverified" ]) # G5 PC2
    verified = described_class.new(config: config.merge(simulator: false), contract: described_class.contract.merge(verified: true))
    expect([ verified.mode, verified.label ]).to eq(%w[real exos])
  end

  it "envoie le type visiteur, le profil et la date de fin, et ne se connecte qu'une fois" do
    person = adapter.create_person(first_name: "Lise", last_name: "Meitner", company: "Atome SA")
    until_at = 2.hours.from_now
    badge = adapter.issue_badge(person.external_ref, access_profile: "contractor", valid_until: until_at)
    medium = simulator.state.media.fetch(badge.external_ref)
    expect(medium).to include(profile: "contractor", status: "Active")
    # Date transmise à la seconde : comparée à la même échéance, jamais à un second « now » (rouge le 23/10, 1,001 s).
    expect(medium[:valid_to]).to be_within(1.second).of(until_at)
    expect(simulator.state.persons.fetch(person.external_ref)[:person_type]).to eq("Visitor")
    expect(simulator.state.requests.count { |_, path| path == "/api/login" }).to eq(1)
  end

  it "se reconnecte une fois sur 401 (session expirée)" do
    person = adapter.create_person(first_name: "A", last_name: "B")
    simulator.expire_sessions!
    expect(adapter.issue_badge(person.external_ref, access_profile: "visitor", valid_until: 1.hour.from_now)).to be_active
    expect(simulator.state.requests.count { |_, path| path == "/api/login" }).to eq(2)
  end

  it "traduit 5xx, 429 et réseau coupé en Unavailable (file de reprise), un autre 4xx en Error" do
    simulator.fail_next!(503)
    expect { adapter.create_person(first_name: "A", last_name: "B") }.to raise_error(Seuil::Adapters::AccessControl::Base::Unavailable)
    simulator.fail_next!(429)
    expect { adapter.create_person(first_name: "A", last_name: "B") }.to raise_error(Seuil::Adapters::AccessControl::Base::Unavailable)
    expect { adapter.issue_badge("inconnu", access_profile: "visitor", valid_until: 1.hour.from_now) }
      .to raise_error(Seuil::Adapters::AccessControl::Base::Error) { |e| expect(e).not_to be_a(Seuil::Adapters::AccessControl::Base::Unavailable) }
    stub_request(:any, /exos\.test/).to_timeout
    expect { described_class.new(config: config).create_person(first_name: "A", last_name: "B") }
      .to raise_error(Seuil::Adapters::AccessControl::Base::Unavailable)
    expect(described_class.new(config: config)).not_to be_healthy
  end

  it "refuse de démarrer sans URL et ne journalise aucune donnée personnelle" do
    expect { described_class.new(config: config.merge(base_url: "")) }.to raise_error(ArgumentError)
    expect { described_class.new(config: config.merge(base_url: "http://exos.acme.example", simulator: false)) }
      .to raise_error(ArgumentError, /HTTPS/)
    expect(described_class.new(config: config.merge(base_url: "http://localhost:3460", simulator: true))).to be_simulated
    lines = []
    allow(Rails.logger).to receive(:info) { |line| lines << line.to_s }
    person = adapter.create_person(first_name: "Lise", last_name: "Meitner", company: "Atome SA")
    adapter.issue_badge(person.external_ref, access_profile: "contractor", valid_until: 1.hour.from_now)
    expect(lines.grep(/exos\.call/).size).to eq(3)
    expect(lines.join).not_to include("Lise", "Meitner", "Atome", "sim-password", "sim-key", person.external_ref)
  end

  it "émet puis désactive un badge de bout en bout par BadgeLifecycle (critère de sortie, contre le simulateur)", :roles do
    acme = create(:tenant, :acme)
    site = create(:site, tenants: [ acme ])
    check_in = with_tenant(acme) do
      create(:check_in, visit: create(:visit, site: site, scheduled_at: Time.current, visitor_type: create(:visitor_type, :contractor)), site: site)
    end
    badge = with_tenant(acme) { BadgeLifecycle.issue!(check_in) }
    badge.update!(adapter: adapter.label)
    with_tenant(acme) { BadgeLifecycle.sync!(badge, adapter: adapter) }
    expect(badge.reload).to have_attributes(sync_state: "issued", adapter: "exos-simulator")
    expect(badge).to be_simulated
    with_tenant(acme) do
      BadgeLifecycle.request_revoke!(badge, reason: "departure")
      BadgeLifecycle.sync!(badge, adapter: adapter)
    end
    expect(badge.reload.sync_state).to eq("deactivated")
    expect(simulator.state.media.fetch(badge.external_ref)[:status]).to eq("Revoked")
  ensure
    SolidQueue::Job.where(class_name: "BadgeSyncJob", finished_at: nil).delete_all
  end
end
