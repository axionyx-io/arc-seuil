# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-02, INT-04, INT-12 (plan du lot 4, vague 0) : outil qui rejoue un contrat supposé
# (config/exos_contract.yml, config/unifi_contract.yml) contre un système réel et ne le confirme que sur un rapport
# concordant, jamais contre le simulateur. Le « système réel » est ici le simulateur Exos déclaré réel (simulator: false)
# ou des réponses UniFi figées : ces specs prouvent l'outil, pas Exos ni UniFi.
RSpec.describe ContractCheck do
  describe "Exos" do
    let(:config) do
      { base_url: "https://exos.test", api_key: "sim-key", username: "svc-seuil", password: "sim-password", tenant_id: "1",
        person_type: "Visitor", timeout: 2, simulator: false }
    end
    let(:simulator) { Seuil::ExosSimulator.new }

    before { stub_request(:any, /exos\.test/).to_rack(simulator) }

    def run(overrides = {})
      described_class.run("exos", adapter: Seuil::Adapters::AccessControl::Exos.new(config: config.merge(overrides)),
                                  base_url: config[:base_url])
    end

    it "rejoue tout le cycle du badge et rend un rapport concordant, sans secret ni donnée de visiteur" do
      report = run
      expect(report).to be_ok
      expect(report.steps.map(&:name)).to eq([ "sonde (health)", "création de la personne", "émission du badge (15 min)",
                                               "lecture du badge actif", "retrait du badge", "lecture du badge retiré" ])
      expect(simulator.state.media.values.map { |m| m[:status] }).to eq([ "Revoked" ])
      markdown = report.to_markdown
      expect(markdown).to include("CONCORDANT", "`exos.test`", report.contract_sha256, "Contrôle Contrat Seuil")
      expect(markdown).not_to include("sim-key", "sim-password", "svc-seuil", "possiblement ACTIF")
    end

    it "arrête le cycle à la première étape en échec quand le système réel ne suit pas le contrat" do
      contract = YAML.safe_load_file(Seuil::Adapters::AccessControl::Exos::CONTRACT_PATH)
      contract["persons"]["id_field"] = "personId" # le système rend un autre nom de champ que le contrat supposé
      stub_request(:any, /exos\.test/).to_rack(Seuil::ExosSimulator.new(contract: contract))
      report = run
      expect(report).not_to be_ok
      expect(report.steps.map(&:status)).to eq([ "ok", "ÉCHEC", "non jouée", "non jouée", "non jouée", "non jouée" ])
      expect(report.steps.second.detail).to include("KeyError")
      expect(report.to_markdown).to include("NON CONCORDANT")
      expect { described_class.confirm!(report) }.to raise_error(described_class::Refused, /non concordant/)
    end

    it "dit qu'un badge réel peut rester actif, et jusqu'à quand, si le retrait échoue (G5 du 13/11, LOW 1)" do
      stub_request(:delete, %r{exos\.test/api/accesstokens/}).to_return(status: 409, body: "{}")
      travel_to(Time.zone.parse("2026-11-13 09:00 UTC")) do
        report = run
        expect(report.steps.map(&:status)).to eq([ "ok", "ok", "ok", "ok", "ÉCHEC", "non jouée" ])
        expect(report.to_markdown).to include("un badge possiblement ACTIF jusqu'à 09:15 UTC")
      end
    end

    # Revue v0 (LOW) : un retrait répondu « faux » est un échec, et un badge relu actif après le retrait reste signalé.
    it "tient un retrait répondu faux pour un échec, et signale le badge encore actif après un retrait accepté" do
      adapter = Seuil::Adapters::AccessControl::Exos.new(config: config)
      allow(adapter).to receive(:revoke_badge).and_return(false)
      report = described_class.run("exos", adapter: adapter, base_url: config[:base_url])
      expect(report.steps.map(&:status).last(2)).to eq([ "ÉCHEC", "non jouée" ])
      expect(report.to_markdown).to include("possiblement ACTIF")
      adapter = Seuil::Adapters::AccessControl::Exos.new(config: config)
      allow(adapter).to receive(:revoke_badge).and_return(true) # accepté, mais rien n'est retiré
      report = described_class.run("exos", adapter: adapter, base_url: config[:base_url])
      expect(report.steps.map(&:status).last(2)).to eq([ "ok", "ÉCHEC" ])
      expect(report.to_markdown).to include("possiblement ACTIF")
    end

    it "rapporte une panne comme un échec, sans lever" do
      simulator.fail_next!(503, times: 3)
      expect(run.steps.first).to have_attributes(status: "ÉCHEC")
    end

    it "ne confirme jamais un contrat contrôlé contre le simulateur" do
      report = run(simulator: true)
      expect(report).to be_ok
      expect(report).to be_simulated
      expect(report.to_markdown).to include("SIMULATEUR")
      expect { described_class.confirm!(report) }.to raise_error(described_class::Refused, /simulateur/)
    end

    it "confirme un contrat concordant en gardant la trace du contrôle, et refuse un contrat modifié depuis" do
      report = run
      Dir.mktmpdir do |dir|
        copy = File.join(dir, "exos_contract.yml")
        FileUtils.cp(Seuil::Adapters::AccessControl::Exos::CONTRACT_PATH, copy)
        described_class.confirm!(report, path: copy)
        line = File.readlines(copy).grep(/^verified:/).sole
        expect(line).to match(/\Averified: true  # confirmé le \d{4}-\d{2}-\d{2} par bin\/contract-check contre exos\.test \(contrat \h{12}\)/)
        expect(YAML.safe_load_file(copy)["verified"]).to be(true)

        FileUtils.cp(Seuil::Adapters::AccessControl::Exos::CONTRACT_PATH, copy)
        File.write(copy, File.read(copy).sub('"/api/persons"', '"/api/v2/persons"'))
        expect { described_class.confirm!(report, path: copy) }.to raise_error(described_class::Refused, /a changé/)
        expect(YAML.safe_load_file(copy)["verified"]).to be(false)
      end
    end
  end

  describe "UniFi" do
    let(:config) { { base_url: "https://unifi.acme.example", api_key: "cle-api-acme", site_id: "site-1", ssid: "Acme-Invites", timeout: 5 } }
    let(:vouchers) { "https://unifi.acme.example/proxy/network/integration/v1/sites/site-1/hotspot/vouchers" }

    def run
      described_class.run("unifi", adapter: Seuil::Adapters::Wifi::Unifi.new(config: config), base_url: config[:base_url])
    end

    it "crée puis supprime un bon d'accès et constate qu'il n'existe plus" do
      stub_request(:get, "https://unifi.acme.example/proxy/network/integration/v1/sites/site-1").to_return(status: 200, body: "{}")
      stub_request(:post, vouchers).to_return(status: 201, body: { vouchers: [ { id: "v-1", code: "11223344" } ] }.to_json)
      stub_request(:delete, "#{vouchers}/v-1").to_return(status: 204).then.to_return(status: 404)
      report = run
      expect(report).to be_ok
      expect(report).not_to be_simulated
      expect(report.to_markdown).not_to include("11223344", "cle-api-acme")
    end

    it "dit jusqu'à quand le bon reste valable si sa suppression échoue" do
      stub_request(:get, "https://unifi.acme.example/proxy/network/integration/v1/sites/site-1").to_return(status: 200, body: "{}")
      stub_request(:post, vouchers).to_return(status: 201, body: { vouchers: [ { id: "v-1", code: "11223344" } ] }.to_json)
      stub_request(:delete, "#{vouchers}/v-1").to_return(status: 400)
      travel_to(Time.zone.parse("2026-11-13 09:00 UTC")) do
        expect(run.to_markdown).to include("un bon d'accès valable jusqu'à 09:15 UTC")
      end
    end

    it "échoue si le contrôleur rend le bon sous un autre champ que celui du contrat" do
      stub_request(:get, "https://unifi.acme.example/proxy/network/integration/v1/sites/site-1").to_return(status: 200, body: "{}")
      stub_request(:post, vouchers).to_return(status: 201, body: { data: [ { id: "v-1", code: "11223344" } ] }.to_json)
      report = run
      expect(report.steps.map(&:status)).to eq([ "ok", "ÉCHEC", "non jouée", "non jouée" ])
    end
  end

  describe "SMS" do
    let(:config) { { base_url: "https://sms.acme.example", account: "AC1", token: "jeton-acme", sender: "Acme", timeout: 5 } }
    let(:base) { "https://sms.acme.example/2010-04-01/Accounts/AC1" }

    def with_env(values)
      allow(ENV).to receive(:[]).and_call_original
      values.each { |key, value| allow(ENV).to receive(:[]).with(key).and_return(value) }
      yield
    end

    def run
      described_class.run("sms", adapter: Seuil::Adapters::Sms::Gateway.new(config: config), base_url: config[:base_url])
    end

    before do
      stub_request(:get, "#{base}.json").to_return(status: 200, body: "{}")
      stub_request(:post, "#{base}/Messages.json").to_return(status: 201, body: { sid: "SM1", status: "queued" }.to_json)
    end

    it "envoie un SMS de contrôle au numéro de l'équipe et relit son statut de remise, sans le numéro ni le jeton dans le rapport" do
      stub_request(:get, "#{base}/Messages/SM1.json").to_return(status: 200, body: { status: "delivered" }.to_json)
      report = with_env("SMS_CHECK_TO" => "+41 79 555 00 01") { run }
      expect(report).to be_ok
      expect(report.steps.map(&:detail)).to eq([ "ok", "accepté (queued)", "delivered" ])
      expect(report.to_markdown).not_to include("555", "jeton-acme")
    end

    it "échoue sans numéro de contrôle, ou si le statut ne se relit pas par le chemin du contrat" do
      expect(with_env("SMS_CHECK_TO" => nil) { run }.steps.map(&:status)).to eq([ "ok", "ÉCHEC", "non jouée" ])
      stub_request(:get, "#{base}/Messages/SM1.json").to_return(status: 404, body: "{}")
      expect(with_env("SMS_CHECK_TO" => "+41795550001") { run }.steps.map(&:status)).to eq([ "ok", "ok", "ÉCHEC" ])
    end
  end

  it "refuse un domaine inconnu" do
    expect { described_class.run("ldap") }.to raise_error(ArgumentError, /domaine inconnu/)
  end
end
