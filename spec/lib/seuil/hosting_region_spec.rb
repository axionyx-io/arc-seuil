# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-06 (hébergement en Suisse ou dans l'UE, édition Cloud) : la région du stockage objet est
# lue dans la configuration et confrontée à la table fermée config/hosting_regions.yml ; hors Suisse et UE, vide ou
# inconnue, elle est refusée (démarrage refusé en production) ; stockage local (Community) sans objet.
RSpec.describe Seuil::HostingRegion do
  def env(region, service: "cloud", endpoint: nil, internal: nil)
    { "SEUIL_STORAGE_SERVICE" => service, "SEUIL_S3_REGION" => region, "SEUIL_S3_ENDPOINT" => endpoint, "SEUIL_S3_INTERNAL" => internal }.compact
  end

  it "admet une région suisse ou européenne de la table, avec son pays" do
    expect(described_class.check(env("eu-central-2"))).to have_attributes(applicable: true, ok: true, country: "CH", place: "Zurich")
    expect(described_class.check(env("ch-gva-2", endpoint: "https://sos-ch-gva-2.exo.io"))).to have_attributes(ok: true, country: "CH")
    expect(described_class.check(env("eu-central-1"))).to have_attributes(ok: true, country: "DE")
  end

  it "refuse une région hors Suisse et UE, inconnue ou vide, et refuse le démarrage" do
    %w[us-east-1 eu-west-2 ap-south-1].each do |region|
      expect(described_class.check(env(region))).to have_attributes(ok: false, reason: a_string_including(region))
    end
    expect(described_class.check(env(" "))).to have_attributes(ok: false, reason: "SEUIL_S3_REGION vide")
    expect { described_class.check!(env("us-east-1")) }.to raise_error(described_class::Refused, /RGPD-06/)
  end

  it "contrôle aussi l'hôte du point d'accès : celui du fournisseur pour la région, ou un hôte interne sans domaine" do
    expect(described_class.check(env("eu-central-2", endpoint: "https://s3.eu-central-2.amazonaws.com"))).to have_attributes(ok: true)
    # Hôte interne sans domaine : seulement sur réglage explicite (un nom court peut être complété par le résolveur).
    expect(described_class.check(env("eu-central-2", endpoint: "http://s3:8333", internal: "1"))).to have_attributes(ok: true)
    expect(described_class.check(env("eu-central-2", endpoint: "http://s3:8333"))).to have_attributes(ok: false)
    # LOW-1 du CDC : région suisse déclarée, stockage aux États-Unis : démarrage refusé.
    expect(described_class.check(env("ch-gva-2", endpoint: "https://s3.us-east-1.amazonaws.com")))
      .to have_attributes(ok: false, reason: a_string_including("sos-ch-gva-2.exo.io"))
    expect { described_class.check!(env("ch-gva-2", endpoint: "https://s3.us-east-1.amazonaws.com")) }.to raise_error(described_class::Refused)
    # Région admise, mais stockage ailleurs : refusé.
    expect(described_class.check(env("eu-central-2", endpoint: "https://s3.us-east-1.amazonaws.com")))
      .to have_attributes(ok: false, reason: a_string_including("s3.us-east-1.amazonaws.com"))
    expect(described_class.check(env("ch-gva-2", endpoint: "https://stockage.example.com"))).to have_attributes(ok: false)
    expect(described_class.check(env("ch-gva-2"))).to have_attributes(ok: false, reason: a_string_including("point d'accès obligatoire"))
  end

  it "ne porte que des régions de Suisse ou de l'UE dans la table (aucune ligne hors CH/UE)" do
    countries = described_class.regions.values.map { |entry| entry.fetch("country") }
    expect(countries - described_class::COUNTRIES).to be_empty
    expect(described_class.regions).not_to include("eu-west-2") # Londres : ni Suisse ni UE
  end

  it "est sans objet pour le stockage local de l'édition Community" do
    expect(described_class.check(env(nil, service: "local"))).to have_attributes(applicable: false, ok: true)
    expect(described_class.check({})).to have_attributes(applicable: false, ok: true)
  end
end
