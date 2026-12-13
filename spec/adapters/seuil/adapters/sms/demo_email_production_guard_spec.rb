# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : INT-12, NOT-07 (refonte visuelle 27/11, point 18 ; jamais un envoi simulé présenté comme réel en
# production, G5 Axionyx du 14/11 09h13) : l'adaptateur SMS de démonstration (« demo_email ») est refusé au démarrage en
# production SANS mode démonstration, comme le factice ; il n'y est jamais livrable ni pris d'un réglage d'entité ; seule
# l'instance de démonstration (SEUIL_DEMO_MODE=1) l'admet.
RSpec.describe Seuil::Adapters::Sms::DemoEmail do
  def with_sms(name)
    allow(Seuil.config).to receive(:dig).and_call_original
    ProductionAdapters::ENV_NONE.each_key do |key|
      domain = key.delete_prefix("SEUIL_").delete_suffix("_ADAPTER").downcase.to_sym
      allow(Seuil.config).to receive(:dig).with(:adapters, domain).and_return(ProductionAdapters::ENV_NONE[key])
    end
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return(name)
  end

  it "refuse le démarrage en production hors démonstration avec SEUIL_SMS_ADAPTER=demo_email, l'admet en démonstration" do
    with_sms("demo_email")
    expect { Seuil::Adapters.production_guard!(production: true, demo: false) }
      .to raise_error(Seuil::Adapters::FakeInProduction, /SEUIL_SMS_ADAPTER=demo_email refusé en production/)
    allow(Seuil::Demo).to receive(:guard!)
    expect { Seuil::Adapters.production_guard!(production: true, demo: true) }.not_to raise_error
  end

  it "ne le rend jamais livrable en production hors démonstration, ni par un réglage d'entité" do
    tenant = create(:tenant, :acme, settings: { "adapters" => { "sms" => "demo_email" } }) # réglé avant (démonstration)
    with_sms("demo_email")
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Seuil::Demo).to receive(:simulations_allowed?).and_return(false)
    expect(Seuil::Adapters.simulation_refused?).to be(true)
    expect([ Seuil::Adapters.deliverable?(:sms), Seuil::Adapters.configured?(:sms) ]).to eq([ false, false ])
    expect(Seuil::Adapters.usable?(described_class.new)).to be(false)
    expect(build(:tenant, :globex, settings: { "adapters" => { "sms" => "demo_email" } })).not_to be_valid # jamais choisi en production
    expect(Seuil::Adapters.tenant_override(tenant, :sms)).to be_nil
    allow(Seuil::Demo).to receive(:simulations_allowed?).and_return(true)
    expect([ Seuil::Adapters.deliverable?(:sms), Seuil::Adapters.configured?(:sms) ]).to eq([ true, true ])
  end

  it "refuse réellement de démarrer l'application en production avec SEUIL_SMS_ADAPTER=demo_email sans mode démonstration" do
    env = ProductionAdapters::ENV_NONE.merge("RAILS_ENV" => "production", "SEUIL_SMS_ADAPTER" => "demo_email", "SECRET_KEY_BASE_DUMMY" => "1",
                                             "SEUIL_DEMO_MODE" => "")
    output, status = Open3.capture2e(env, "bin/rails", "runner", "puts :demarre")
    expect(status.success?).to be(false)
    expect(output).to include("SEUIL_SMS_ADAPTER=demo_email refusé en production")
  end
end
