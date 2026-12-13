# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-04 (identifiant invité valable pour la durée de la visite, QR WIFI:). Revue du 12/11 (T10) :
# connecteur UniFi (bons d'accès hotspot, Integration API), contrat à vérifier (config/unifi_contract.yml).
RSpec.describe Seuil::Adapters::Wifi::Unifi do
  let(:config) { { base_url: "https://unifi.acme.example", api_key: "cle-api-acme", site_id: "site-1", ssid: "Acme-Invites", timeout: 5 } }
  let(:adapter) { described_class.new(config: config) }
  let(:vouchers) { "https://unifi.acme.example/proxy/network/integration/v1/sites/site-1/hotspot/vouchers" }

  before do
    stub_request(:post, vouchers).with(headers: { "X-API-KEY" => "cle-api-acme" })
                                 .to_return(status: 201, body: { vouchers: [ { id: "v-42", code: "4815162342" } ] }.to_json)
    stub_request(:delete, "#{vouchers}/v-42").to_return(status: 204).then.to_return(status: 404)
    stub_request(:get, "https://unifi.acme.example/proxy/network/integration/v1/sites/site-1").to_return(status: 200, body: "{}")
  end

  it_behaves_like "un adaptateur Wi-Fi"
  it_behaves_like "contrat d'interface : verbe HTTP hors liste refusé au chargement", [ :vouchers, :create ]

  it "demande un bon d'un seul appareil pour la durée de la visite et le rend comme accès « voucher »" do
    from = Time.zone.parse("2026-11-12 10:00")
    cred = adapter.create_guest(label: "visitor-0a1b2c3d", valid_from: from, valid_until: from + 90.minutes)
    expect(a_request(:post, vouchers).with(body: { count: 1, name: "visitor-0a1b2c3d", timeLimitMinutes: 90, authorizedGuestLimit: 1 }.to_json))
      .to have_been_made
    expect([ cred.external_id, cred.ssid, cred.password, cred.auth ]).to eq([ "v-42", "Acme-Invites", "4815162342", "voucher" ])
  end

  it "se dit « contrat NON vérifié » tant que le contrat n'est pas confirmé, et refuse le HTTP en clair" do
    expect([ adapter.mode, adapter.label ]).to eq([ "unverified", "unifi-unverified" ])
    expect(described_class.new(config: config, contract: described_class.contract.merge(verified: true)).mode).to eq("real")
    expect { described_class.new(config: config.merge(base_url: "http://unifi.acme.example")) }.to raise_error(ArgumentError, /HTTPS/)
    expect { described_class.new(config: config.merge(api_key: "")) }.to raise_error(ArgumentError, /api_key/)
  end

  it "met en reprise une panne du contrôleur et ne journalise jamais le code du bon" do
    stub_request(:post, vouchers).to_return(status: 503)
    expect { adapter.create_guest(label: "x", valid_from: Time.current, valid_until: 1.hour.from_now) }
      .to raise_error(Seuil::Adapters::Wifi::Base::Unavailable)
    stub_request(:post, vouchers).to_return(status: 201, body: { vouchers: [ { id: "v-7", code: "99887766" } ] }.to_json)
    logged = []
    allow(Rails.logger).to receive(:info) { |line| logged << line }
    adapter.create_guest(label: "x", valid_from: Time.current, valid_until: 1.hour.from_now)
    expect(logged.join).to include("unifi.call").and(include("%{site_id}"))
    expect(logged.join).not_to include("99887766")
  end
end
