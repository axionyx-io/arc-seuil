# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-01, INT-02, INT-03, INT-04, INT-05, INT-06, INT-07, INT-10, INT-11, INT-12, OPT-03, VIS-15
# Refonte visuelle du 27/11, point 12 (audit des trous de la démo, trou C) : l'écran Intégrations affichait des clés
# techniques brutes (« fake », « daily_passphrase », « smtp », « none »…), disait la messagerie « Système réel configuré »
# alors que la démonstration remet tout dans sa propre boîte de réception, et la boîte Outlook « Non relié » à côté d'une
# invitation simulée exerçable. Chaque adaptateur possible de chaque domaine a un libellé humain en FR, DE et EN.
RSpec.describe "Écran Intégrations : libellés humains et modes de la démonstration", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:locales) do
    %w[fr de en].index_with { |code| JSON.parse(Rails.root.join("app/frontend/locales/#{code}.json").read).dig("app", "integrations") }
  end

  before do
    create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ])
    map_groups!(acme)
  end

  # Adaptateurs du registre, lus sur les fichiers (une nouvelle classe sans libellé fait échouer cet exemple).
  def registry_adapters
    Seuil::Adapters::DOMAINS.flat_map do |domain|
      Rails.root.glob("app/adapters/seuil/adapters/#{domain}/*.rb").map { |path| path.basename(".rb").to_s }
           .select { |name| Seuil::Adapters.known?(domain, name) }.map { |name| [ domain.to_s, name ] }
    end
  end

  it "a un libellé traduit pour chaque adaptateur possible de chaque domaine, dans chaque langue, et pour chaque mode" do
    adapters = registry_adapters + WalletPass.describe.map { |row| [ row[:domain], row[:adapter] ] } +
               [ %w[messaging demo_inbox], %w[mailbox demo_form] ]
    expect(adapters.map(&:first).uniq).to match_array(Seuil::Adapters::DOMAINS.map(&:to_s) + %w[wallet_apple wallet_google])
    expect(adapters.size).to be >= 30
    modes = %w[none simulated manual unverified real misconfigured absent demo_inbox demo_form demo_directory]
    locales.each do |code, messages|
      adapters.each do |domain, name|
        label = messages.dig("adapters", domain, name)
        expect(label).to be_present, "#{code} : libellé manquant pour #{domain}/#{name}"
        expect(label).not_to eq(name)
      end
      expect(messages.dig("adapters", "unknown")).to be_present, "#{code} : libellé générique manquant"
      modes.each { |mode| expect(messages.dig("modes", mode)).to be_present, "#{code} : mode #{mode}" }
      expect(messages.dig("modes", "unknown")).to be_present
    end
  end

  context "without demo mode (hors démonstration)" do
    it "laisse la messagerie SMTP « réelle » et la boîte des invitations non reliée" do
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:adapters, :messaging).and_return("smtp")
      sign_in("b.keller")
      get "/app/admin/integrations", as: :json
      rows = response.parsed_body["integrations"].index_by { |row| row["domain"] }
      expect(rows["messaging"]).to include("adapter" => "smtp", "mode" => "real")
      expect(rows["mailbox"]).to include("adapter" => "fake", "mode" => "simulated") # test : factice par défaut
      expect(response.parsed_body["demo"]).to be(false)
    end
  end

  context "with demo mode (SEUIL_DEMO_MODE=1)" do
    before do
      allow(Seuil::Demo).to receive(:enabled?).and_return(true)
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:adapters, :messaging).and_return("smtp")
      allow(Seuil.config).to receive(:dig).with(:adapters, :mailbox).and_return("none")
    end

    it "dit la messagerie remise dans la boîte de la démonstration, jamais « réelle », et l'invitation Outlook simulée ci-dessous" do
      sign_in("b.keller")
      get "/app/admin/integrations", as: :json
      rows = response.parsed_body["integrations"].index_by { |row| row["domain"] }
      expect(rows["messaging"]).to include("adapter" => "demo_inbox", "mode" => "demo_inbox", "simulated" => true)
      expect(rows["mailbox"]).to include("adapter" => "demo_form", "mode" => "demo_form", "simulated" => true)
      # Seule l'impression par le navigateur du poste reste « réelle » : elle n'a besoin d'aucun système extérieur.
      expect(response.parsed_body["integrations"].select { |row| row["mode"] == "real" }.pluck("domain")).to eq(%w[printing])
      # Saisie de l'invitation dans le fuseau du site par défaut (même règle que DemoInvitationsController).
      expect(response.parsed_body["demo_invitation_zone"]).to eq("Europe/Zurich")
    end

    # (L4 de la G5, ordre d'Axionyx du 28/11, lot C) : « boîte de démonstration » seulement si le réglage
    # SMTP RÉEL d'Action Mailer vise la boîte interne de la démonstration ; un relais SMTP réel reste « réel ».
    it "SMTP réel (hôte hors de la boîte de démonstration) : mode « réel », jamais « démonstration »" do
      allow(ActionMailer::Base).to receive_messages(delivery_method: :smtp, smtp_settings: { address: "smtp.acme.example", port: 587 })
      sign_in("b.keller")
      get "/app/admin/integrations", as: :json
      rows = response.parsed_body["integrations"].index_by { |row| row["domain"] }
      expect(rows["messaging"]).to include("adapter" => "smtp", "mode" => "real")
      expect(rows["messaging"]["mode"]).not_to eq("demo_inbox")
    end

    it "SMTP vers la boîte interne de la démonstration (hôte mailpit) : « boîte de démonstration »" do
      allow(ActionMailer::Base).to receive_messages(delivery_method: :smtp, smtp_settings: { address: "mailpit", port: 1025 })
      sign_in("b.keller")
      get "/app/admin/integrations", as: :json
      rows = response.parsed_body["integrations"].index_by { |row| row["domain"] }
      expect(rows["messaging"]).to include("adapter" => "demo_inbox", "mode" => "demo_inbox")
    end

    it "garde la règle de remise intacte : la messagerie reste celle de l'installation (describe n'est pas changé)" do
      expect(Seuil::Adapters.describe(:messaging)).to include(adapter: "smtp", mode: "real")
    end
  end
end
