# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : INT-10, INT-12, NOT-06, NOT-07 (jamais un envoi simulé présenté comme réel en production ; G5
# Axionyx du 14/11 09h13, revue de 1487bf9) : démarrage refusé si Teams ou le SMS est réglé sur « fake » en
# production ; « none » (non relié) par défaut ; remise jamais possible vers une simulation en production.
RSpec.describe Seuil::Adapters, ".production_guard!" do
  def with_adapter(domain, name)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, domain).and_return(name)
  end

  def production_safe
    %i[directory access_control intranet sms teams mailbox].index_with("none").merge(wifi: "daily_passphrase", printing: "browser", messaging: "smtp")
  end

  def with_adapters(teams:, sms:)
    allow(Seuil.config).to receive(:dig).and_call_original
    # Les autres domaines hors du .env de développement (fake, refusé en production pour tous les domaines).
    production_safe.except(:teams, :sms).each { |domain, name| allow(Seuil.config).to receive(:dig).with(:adapters, domain).and_return(name) }
    allow(Seuil.config).to receive(:dig).with(:adapters, :teams).and_return(teams)
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return(sms)
  end

  it "refuse le démarrage en production avec SEUIL_TEAMS_ADAPTER ou SEUIL_SMS_ADAPTER=fake, en nommant la variable" do
    { "TEAMS" => { teams: "fake", sms: "none" }, "SMS" => { teams: "none", sms: "fake" } }.each do |name, adapters|
      with_adapters(**adapters)
      expect { described_class.production_guard!(production: true) }
        .to raise_error(Seuil::Adapters::FakeInProduction, /SEUIL_#{name}_ADAPTER=fake refusé en production/)
    end
    with_adapters(teams: "none", sms: "gateway")
    expect { described_class.production_guard!(production: true) }.not_to raise_error
    with_adapters(teams: "fake", sms: "fake")
    expect { described_class.production_guard!(production: false) }.not_to raise_error # simulation permise hors production
  end

  it "ne rend jamais livrable une simulation en production, ni un domaine non relié" do
    with_adapter(:teams, "fake")
    expect(described_class.deliverable?(:teams)).to be(true) # test et développement
    allow(Rails.env).to receive(:production?).and_return(true)
    expect(described_class.deliverable?(:teams)).to be(false)
    with_adapter(:teams, "none")
    expect([ described_class.deliverable?(:teams), described_class.describe(:teams)[:mode] ]).to eq([ false, "none" ])
    with_adapter(:sms, "none")
    expect(described_class.deliverable?(:sms)).to be(false)
  end

  it "refuse réellement de démarrer l'application en production avec SEUIL_TEAMS_ADAPTER=fake" do
    env = ProductionAdapters::ENV_NONE.merge("RAILS_ENV" => "production", "SEUIL_TEAMS_ADAPTER" => "fake", "SECRET_KEY_BASE_DUMMY" => "1")
    output, status = Open3.capture2e(env, "bin/rails", "runner", "puts :demarre")
    expect(status.success?).to be(false)
    expect(output).to include("SEUIL_TEAMS_ADAPTER=fake refusé en production")
    output, status = Open3.capture2e(env.merge("SEUIL_TEAMS_ADAPTER" => "none", "SEUIL_SMS_ADAPTER" => "none"), "bin/rails", "runner", "puts :demarre")
    expect([ status.success?, output ]).to match([ true, include("demarre") ])
  end
end
