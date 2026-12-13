# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §3.2 et §3.3 (modules Cloud dans un moteur séparé branché sur des points d'extension du
# cœur), ADR-0020. Le cœur démarre et sert l'édition Community sans aucun code Cloud : points d'extension nuls par
# défaut, indicateurs désactivés, aucun moteur monté ; aucun fichier du cœur ne cite le moteur. Un moteur s'enregistre
# et ses implémentations sont rendues (dont l'envoi au nom de la plateforme, après le choix de l'entité) ; un nom inconnu est refusé (jamais une activation silencieuse).
RSpec.describe Seuil::Extensions do
  after do
    described_class.reset!
    Seuil::Features.reset!
  end

  it "sert l'édition Community sans moteur : implémentations nulles, indicateurs éteints, aucun moteur monté" do
    expect(Seuil::Extensions::POINTS.map { |point| described_class.registered?(point) }).to all(be(false))
    expect(described_class.for(:billing).suspended?(Tenant.new)).to be(false)
    expect(described_class.for(:signup).available?).to be(false)
    expect(described_class.for(:console).available?).to be(false)
    expect(described_class.for(:platform_delivery).adapter_name(:messaging, Tenant.new)).to be_nil
    expect(Seuil::Features::KNOWN.map { |name| Seuil::Features.enabled?(name) }).to all(be(false))
    expect(described_class.mounts).to eq([])
  end

  it "n'importe jamais de code Cloud : aucun fichier du cœur ne cite le moteur (constante, gem ou require)" do
    files = Dir[Rails.root.join("{app,lib,config,db}/**/*.{rb,yml,erb,ts,vue}")]
    offenders = files.select { |file| File.read(file).match?(/SeuilCloud|require\s+["']seuil[-_]cloud|gem\s+["']seuil[-_]cloud/) }
    expect(offenders).to eq([])
    expect(File.read(Rails.root.join("Gemfile"))).not_to match(/seuil[-_]cloud/)
  end

  it "rend l'implémentation d'un moteur enregistré, monte ses routes, et refuse un point ou un indicateur inconnus" do
    billing = Module.new { def self.suspended?(_tenant) = true }
    described_class.register(:billing, billing)
    expect(described_class.for(:billing)).to eq(billing)
    expect { described_class.register(:payments, billing) }.to raise_error(Seuil::Extensions::Unknown)
    expect { Seuil::Features.enabled?(:cloud_sigup) }.to raise_error(Seuil::Features::Unknown)
    Seuil::Features.enable!(:cloud_billing)
    expect(Seuil::Features.enabled?(:cloud_billing)).to be(true)
  end

  it "envoie au nom de la plateforme seulement sans choix de l'entité, et jamais par un adaptateur inconnu" do
    acme = Tenant.new(settings: {})
    globex = Tenant.new(settings: { "adapters" => { "messaging" => "fake" } })
    platform = Module.new { def self.adapter_name(domain, _tenant) = { messaging: "smtp", sms: "inexistant" }[domain] }
    described_class.register(:platform_delivery, platform)
    expect(Seuil::Adapters.name_for(:messaging, tenant: acme)).to eq("smtp")
    expect(Seuil::Adapters.name_for(:messaging, tenant: globex)).to eq("fake")
    expect(Seuil::Adapters.name_for(:sms, tenant: acme)).to eq(Seuil::Adapters.name_for(:sms))
    expect(Seuil::Adapters.name_for(:messaging)).to eq(Seuil.config.dig(:adapters, :messaging).presence&.to_s || "fake")
  end

  it "ne rend jamais le factice en production sans configuration, même proposé par la plateforme : « none »" do
    tenant = Tenant.new(settings: {})
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return(nil)
    expect(Seuil::Adapters.name_for(:sms, tenant: tenant, production: true)).to eq("none")
    expect(Seuil::Adapters.name_for(:sms, production: true)).to eq("none")
    expect(Seuil::Adapters.for(:sms, name: Seuil::Adapters.name_for(:sms, production: true)).mode).to eq("none")
    described_class.register(:platform_delivery, Module.new { def self.adapter_name(_domain, _tenant) = "fake" })
    expect(Seuil::Adapters.name_for(:sms, tenant: tenant, production: true)).to eq("none")
    expect(Seuil::Adapters.name_for(:sms, tenant: tenant, production: false)).to eq("fake")
  end

  it "lit les indicateurs de SEUIL_FEATURES et refuse un nom inconnu" do
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("SEUIL_FEATURES", "").and_return("cloud_signup, cloud_console")
    expect(%i[cloud_signup cloud_console cloud_billing].map { |name| Seuil::Features.enabled?(name) }).to eq([ true, true, false ])
    Seuil::Features.reset!
    allow(ENV).to receive(:fetch).with("SEUIL_FEATURES", "").and_return("cloud_sigup")
    expect { Seuil::Features.enabled?(:cloud_signup) }.to raise_error(Seuil::Features::Unknown, /cloud_sigup/)
  end
end
