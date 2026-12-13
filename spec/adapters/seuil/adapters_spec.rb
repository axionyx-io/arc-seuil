# frozen_string_literal: true

require "rails_helper"

RSpec.describe Seuil::Adapters do
  it "résout chaque domaine depuis la configuration, avec le factice par défaut" do
    expect(described_class.for(:access_control)).to be_a(Seuil::Adapters::AccessControl::Fake)
    expect(described_class.for(:wifi, name: "fake")).to be_a(Seuil::Adapters::Wifi::Fake)
    expect(Rails.root.join("config/seuil.yml").read).to include('ENV.fetch("SEUIL_WIFI_ADAPTER", "daily_passphrase")') # défaut Q2
    expect(described_class.for(:sms)).to be_a(Seuil::Adapters::Sms::Fake)
    expect(described_class.for(:intranet)).to be_a(Seuil::Adapters::Intranet::Fake)
    expect(described_class.for(:printing, name: "fake")).to be_a(Seuil::Adapters::Printing::Fake)
  end

  it "accepte une surcharge par entité (édition Cloud) et des options de construction" do
    tenant = Struct.new(:settings).new({ "adapters" => { "wifi" => "fake" } })
    expect(described_class.for(:wifi, tenant: tenant, ssid: "Cloud-Guest").create_guest(label: "a", valid_from: Time.current, valid_until: 1.hour.from_now).ssid)
      .to eq("Cloud-Guest")
  end

  it "décrit chaque domaine sans jamais présenter un factice comme réel (INT-02)" do
    expect(described_class.describe(:access_control)).to include(adapter: "fake", label: "fake", simulated: true)
    expect(described_class.describe(:printing)).to include(adapter: "browser", simulated: false)
    expect(described_class.describe(:wifi, tenant: Struct.new(:settings).new({ "adapters" => { "wifi" => "inconnu" } })))
      .to include(error: "UnknownAdapter", simulated: false)
    allow(Seuil::Adapters::AccessControl::Exos).to receive(:new).and_raise(URI::InvalidURIError, "bad URI(is not URI?)")
    tenant = Struct.new(:settings).new({ "adapters" => { "access_control" => "exos" } })
    expect(described_class.describe(:access_control, tenant: tenant)).to include(mode: "misconfigured", error: "InvalidURIError")
  end

  # Plan du lot 4, vague 0 : la surcharge lisait une colonne absente (tenants.settings) ; les exemples ci-dessus passaient
  # par une Struct et ne le voyaient pas.
  it "applique la surcharge réglée en base pour une entité à elle seule" do
    default = described_class.name_for(:wifi)
    other = default == "fake" ? "daily_passphrase" : "fake"
    acme = create(:tenant, settings: { adapters: { wifi: other } })
    globex = create(:tenant)
    expect(described_class.name_for(:wifi, tenant: Tenant.find(acme.id))).to eq(other)
    expect(described_class.name_for(:wifi, tenant: Tenant.find(globex.id))).to eq(default)
    expect(described_class.name_for(:sms, tenant: Tenant.find(acme.id))).to eq(described_class.name_for(:sms))
  end

  it "refuse une surcharge vers un domaine, un adaptateur ou un réglage inconnu" do
    expect(build(:tenant, settings: { "adapters" => { "wifi" => "inconnu" } })).not_to be_valid
    expect(build(:tenant, settings: { "adapters" => { "badges" => "fake" } })).not_to be_valid
    expect(build(:tenant, settings: { "adapters" => { "wifi" => "../fake" } })).not_to be_valid
    expect(build(:tenant, settings: { "adapters" => { "wifi" => "base" } })).not_to be_valid
    expect(build(:tenant, settings: { "autre" => {} })).not_to be_valid
    expect(build(:tenant, settings: { "adapters" => { "wifi" => "fake" } })).to be_valid
  end

  # Exigences couvertes : INT-12. Seul un adaptateur du domaine se règle : ni une classe de valeur, ni un module.
  it "refuse une surcharge vers une classe du domaine qui n'est pas un adaptateur" do
    expect(build(:tenant, settings: { "adapters" => { "sms" => "message_ref" } })).not_to be_valid
    expect(build(:tenant, settings: { "adapters" => { "wifi" => "credential" } })).not_to be_valid
    expect(build(:tenant, settings: { "adapters" => { "sms" => "phone_number" } })).not_to be_valid
    expect(build(:tenant, settings: { "adapters" => { "sms" => "gateway" } })).to be_valid
  end

  # Exigences couvertes : INT-12 (passerelle SMS réglée par entité).
  it "règle la passerelle SMS réelle pour une entité seulement, jamais présentée comme réelle tant que le contrat n'est pas confirmé" do
    allow(Seuil.config).to receive(:[]).and_call_original
    allow(Seuil.config).to receive(:[]).with(:sms_gateway)
      .and_return({ base_url: "https://sms.acme.example", account: "AC1", token: "t", sender: "Acme", timeout: 5 })
    acme = Tenant.find(create(:tenant, settings: { adapters: { sms: "gateway" } }).id)
    globex = Tenant.find(create(:tenant).id)
    expect(described_class.for(:sms, tenant: acme)).to be_a(Seuil::Adapters::Sms::Gateway)
    expect(described_class.for(:sms, tenant: globex)).to be_a(Seuil::Adapters::Sms::Fake)
    expect(described_class.describe(:sms, tenant: acme)).to include(adapter: "gateway", label: "gateway-unverified", mode: "unverified")
    expect(described_class.describe(:sms, tenant: globex)).to include(mode: "simulated")
  end

  it "refuse en production une surcharge vers un adaptateur factice (G5 du 13/11, LOW 2)" do
    allow(Rails.env).to receive(:production?).and_return(true)
    expect(build(:tenant, settings: { "adapters" => { "access_control" => "fake" } })).not_to be_valid
    expect(build(:tenant, settings: { "adapters" => { "wifi" => "daily_passphrase" } })).to be_valid
  end

  # Revue v0 (LOW) : jugé sur l'instance, pas sur le nom : Exos pointé sur le simulateur fourni est refusé aussi.
  it "refuse en production une surcharge vers un connecteur réel réglé sur le simulateur, et un connecteur impossible à construire" do
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Seuil.config).to receive(:[]).and_call_original
    allow(Seuil.config).to receive(:[]).with(:exos).and_return(base_url: "https://exos.example", api_key: "k", username: "u", password: "p",
                                                               tenant_id: "1", person_type: "Visitor", timeout: 2, simulator: true)
    expect(build(:tenant, settings: { "adapters" => { "access_control" => "exos" } })).not_to be_valid
    allow(Seuil.config).to receive(:[]).with(:exos).and_return(base_url: "", simulator: false) # réglage absent
    expect(build(:tenant, settings: { "adapters" => { "access_control" => "exos" } })).not_to be_valid
  end

  # Revue 14e50a1 (LOW) : les adaptateurs ne sont construits qu'au changement du réglage, jamais à chaque enregistrement.
  it "ne construit les adaptateurs qu'au changement du réglage de l'entité" do
    allow(Rails.env).to receive(:production?).and_return(true) # seul cas où le réglage construit l'adaptateur
    tenant = create(:tenant, settings: { "adapters" => { "wifi" => "daily_passphrase" } })
    allow(described_class).to receive(:for).and_call_original
    tenant.update!(name: "Acme SA (renommée)")
    expect(described_class).not_to have_received(:for)
    tenant.assign_attributes(settings: { "adapters" => { "wifi" => "daily_passphrase", "printing" => "fake" } })
    expect(tenant).not_to be_valid # réglage changé : jugé, le factice refusé en production
    expect(described_class).to have_received(:for).with("wifi", name: "daily_passphrase")
  end

  # G5 Axionyx du 14/11 12h04 (revue 325cf5e, LOW) : une erreur de base pendant le jugement du réglage remonte, jamais
  # prise pour « adaptateur simulé ».
  it "laisse remonter une erreur de base pendant le jugement du réglage en production" do
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(described_class).to receive(:for).and_raise(ActiveRecord::ConnectionNotEstablished, "base injoignable")
    tenant = build(:tenant, settings: { "adapters" => { "wifi" => "daily_passphrase" } })
    expect { tenant.valid? }.to raise_error(ActiveRecord::ConnectionNotEstablished)
  end
end
