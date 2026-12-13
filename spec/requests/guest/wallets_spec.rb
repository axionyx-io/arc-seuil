# frozen_string_literal: true

require "rails_helper"
require "zip"

# Exigences couvertes : OPT-03 (pass visiteur ajouté à Apple Wallet / Google Wallet), de l'invitation au pass : les
# liens Wallet n'apparaissent dans l'invitation que si l'émetteur est configuré ; le lien signé sert le .pkpass (type
# MIME Apple, jamais en cache) ou redirige vers Google Wallet ; lien altéré, visite annulée ou émetteur absent : 410 (comme tout lien visiteur inconnu).
RSpec.describe "Pass visiteur Wallet (OPT-03)", :midday, :roles do
  # V2-8 : pass Wallet coupé par défaut, activé ici par l'entité (réglage « Pass Wallet »).
  let(:acme) { create(:tenant, :acme, wallet_pass: true) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:participation) do
    with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: 1.day.from_now, host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
    end
  end
  let(:apple) do
    key = OpenSSL::PKey::RSA.new(2048)
    cert = OpenSSL::X509::Certificate.new.tap do |c|
      c.version = 2
      c.serial = 1
      c.subject = c.issuer = OpenSSL::X509::Name.parse("CN=Test")
      c.public_key = key.public_key
      c.not_before = 1.day.ago
      c.not_after = 1.year.from_now
      c.sign(key, OpenSSL::Digest.new("SHA256"))
    end
    WalletPass::Apple::Config.new(pass_type_id: "pass.example.seuil", team_id: "TEAM000001", certificate: cert, key: key, wwdr: cert)
  end
  let(:google) { WalletPass::Google::Config.new(issuer_id: "3388000000000000000", service_account: "seuil@example.iam.gserviceaccount.com", key: OpenSSL::PKey::RSA.new(2048)) }

  def invitation = with_tenant(acme) { I18n.with_locale(:fr) { VisitorMailer.with(visit_visitor: participation).invitation.message } }
  def link(mail, label) = mail.html_part.decoded[%r{href="([^"]+)"[^>]*>#{label}}, 1]

  it "n'ajoute aucun lien Wallet à l'invitation tant qu'aucun émetteur n'est configuré" do
    expect(invitation.html_part.decoded).not_to include("Wallet")
  end

  # Audit neutre du 26/11 (ROUGE OPT-03 : « Non configuré », aucune version de test dans la démo) : sur l'instance de
  # démonstration sans compte Apple ni Google, l'invitation propose un APERÇU du pass, dit « simulation ».
  it "démonstration : lien d'aperçu simulé dans l'invitation, page qui le dit, et rien hors démonstration" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    url = link(invitation, "Voir l(?:'|&#39;)aperçu du pass")
    expect(url).to be_present
    expect(invitation.html_part.decoded).not_to include("Apple Wallet</a>")
    get URI(url).request_uri
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("SIMULATION", "Acme — siège", "data:image/")
    expect(response.body).not_to include("Curie")
    expect(response.headers["Cache-Control"]).to include("no-store")
    allow(Seuil::Demo).to receive(:enabled?).and_return(false)
    get URI(url).request_uri
    expect(response).to have_http_status(:gone)
  end

  it "met les deux liens dans l'invitation, sert le .pkpass signé et redirige vers Google Wallet" do
    allow(WalletPass::Apple).to receive(:config).and_return(apple)
    allow(WalletPass::Google).to receive(:config).and_return(google)
    mail = invitation
    expect(mail.text_part.decoded).to include("Ajoutez votre invitation à votre téléphone")
    get URI(link(mail, "Apple Wallet")).request_uri
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/vnd.apple.pkpass")
    expect(response.headers["Cache-Control"]).to include("no-store")
    names = []
    Zip::File.open_buffer(StringIO.new(response.body)) { |zip| zip.each { |entry| names << entry.name } }
    expect(names).to include("pass.json", "manifest.json", "signature")
    get URI(link(mail, "Google Wallet")).request_uri
    expect(response).to have_http_status(:found)
    expect(response.location).to start_with("https://pay.google.com/gp/v/save/")
  end

  it "refuse un lien altéré, une visite annulée et un émetteur non configuré (410 neutre)" do
    allow(WalletPass::Apple).to receive(:config).and_return(apple)
    path = URI(link(invitation, "Apple Wallet")).path
    get path.sub(%r{/apple\z}, "x/apple")
    expect(response).to have_http_status(:gone)
    get path.sub(%r{/apple\z}, "/google")
    expect(response).to have_http_status(:gone) # Google non configuré
    with_tenant(acme) { participation.visit.update!(status: "cancelled") }
    get path
    expect(response).to have_http_status(:gone)
  end

  it "montre à l'administrateur le pass Wallet « non configuré » ou « non vérifié », jamais « réel » (écran Intégrations)" do
    map_groups!(acme)
    sign_in("b.keller")
    get "/app/admin/integrations", as: :json
    rows = response.parsed_body["integrations"].index_by { |row| row["domain"] }
    expect(rows.values_at("wallet_apple", "wallet_google").map { |row| row["mode"] }).to eq(%w[absent absent])
    allow(WalletPass::Apple).to receive(:config).and_return(apple)
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body["integrations"].find { |row| row["domain"] == "wallet_apple" }["mode"]).to eq("unverified")
  end

  it "refuse le pass d'une participation annulée (désistement d'une visite de groupe), visite maintenue" do
    allow(WalletPass::Apple).to receive(:config).and_return(apple)
    path = URI(link(invitation, "Apple Wallet")).path
    with_tenant(acme) { participation.update!(status: "cancelled") }
    get path
    expect(response).to have_http_status(:gone)
    expect(with_tenant(acme) { participation.visit.reload.status }).not_to eq("cancelled")
  end

  it "limite les appels à 10 par heure et par jeton (429) : chaque pass est signé en RSA", :frozen_clock do
    allow(WalletPass::Google).to receive(:config).and_return(google)
    path = URI(link(invitation, "Google Wallet")).path
    10.times do |i|
      get path, env: { "REMOTE_ADDR" => "203.0.113.#{i + 1}" }
      expect(response).to have_http_status(:found)
    end
    get path, env: { "REMOTE_ADDR" => "203.0.113.99" }
    expect(response).to have_http_status(:too_many_requests)
  end
end
