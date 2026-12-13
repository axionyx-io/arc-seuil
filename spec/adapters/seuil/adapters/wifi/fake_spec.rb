# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-04 (simulation du contrôleur Wi-Fi : nom du réseau remis au visiteur = celui réglé sur la fiche
# du site pour l'entité, décision d'Axionyx du 28/11 22h44).

RSpec.describe Seuil::Adapters::Wifi::Fake do
  let(:adapter) { described_class.new(ssid: "Acme-Guest") }

  it_behaves_like "un adaptateur Wi-Fi"

  it "utilise le SSID configuré" do
    expect(adapter.create_guest(label: "x", valid_from: Time.current, valid_until: 1.hour.from_now).ssid).to eq("Acme-Guest")
  end

  it "remet le nom du réseau réglé sur la fiche du site pour l'entité, sinon le SSID passé, sinon Guest-WiFi" do
    set = Struct.new(:wifi_ssid)
    window = { label: "x", valid_from: Time.current, valid_until: 1.hour.from_now }
    expect([ described_class.new(ssid: "Acme-Guest", site_tenant: set.new("Hall Invités")).create_guest(**window).ssid,
             described_class.new(ssid: "Acme-Guest", site_tenant: set.new("")).create_guest(**window).ssid,
             described_class.new.create_guest(**window).ssid ]).to eq([ "Hall Invités", "Acme-Guest", "Guest-WiFi" ])
  end
end
