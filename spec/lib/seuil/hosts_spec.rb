# frozen_string_literal: true

require "rails_helper"

RSpec.describe Seuil::Hosts do
  it "autorise SEUIL_HOST et SEUIL_EXTRA_HOSTS, en minuscules et sans doublon" do
    hosts = described_class.from_env("SEUIL_HOST" => "Seuil.Acme.example", "SEUIL_EXTRA_HOSTS" => " accueil.acme.example, seuil.acme.example ")
    expect(hosts).to eq(%w[seuil.acme.example accueil.acme.example])
  end

  it "refuse de démarrer en production sans hôte, sauf pendant la compilation des fichiers" do
    expect { described_class.from_env({}) }.to raise_error(described_class::Missing)
    expect(described_class.from_env("SECRET_KEY_BASE_DUMMY" => "1")).to eq([])
  end

  it "refuse au démarrage un hôte avec schéma, port ou chemin (G5 de contrôle du PC1)" do
    %w[https://seuil.acme.example seuil.acme.example:443 seuil.acme.example/app -seuil.example].each do |host|
      expect { described_class.from_env("SEUIL_HOST" => host) }.to raise_error(described_class::Invalid)
    end
    expect { described_class.from_env("SEUIL_HOST" => "seuil.acme.example", "SEUIL_EXTRA_HOSTS" => "x:1") }.to raise_error(described_class::Invalid)
    expect(described_class.from_env("SEUIL_HOST" => "10.0.0.5")).to eq([ "10.0.0.5" ])
  end

  it "est branché dans la configuration de production, sonde /up exclue" do
    production = Rails.root.join("config/environments/production.rb").read
    expect(production).to include("config.hosts = Seuil::Hosts.from_env", "request.path == \"/up\"")
  end
end
