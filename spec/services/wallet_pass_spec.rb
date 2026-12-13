# frozen_string_literal: true

require "rails_helper"
require "zip"

# Exigences couvertes : OPT-03 (pass visiteur ajouté à Apple Wallet / Google Wallet) : structure du .pkpass (pass.json,
# icônes, manifeste SHA-1 de chaque fichier, signature PKCS #7 détachée vérifiée contre la chaîne WWDR) et JWT
# « Enregistrer dans Google Wallet » (RS256 vérifié) ; le pass porte le même jeton que le QR d'arrivée, aucun identifiant
# en clair, ni nom ni coordonnées du visiteur. Certificats de TEST générés ici : le compte réel d'Axionyx manque encore.
RSpec.describe WalletPass, :midday, :roles do
  # V2-8 : pass Wallet coupé par défaut, activé ici par l'entité.
  let(:acme) { create(:tenant, :acme, wallet_pass: true) }
  let(:site) { create(:site, name: "Acme — siège", address: "Rue de l'Industrie 12, 1400 Yverdon", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:participation) do
    with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: 2.days.from_now.change(hour: 9, min: 30))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
    end
  end

  # Chaîne de test : une « WWDR » auto-signée qui signe le certificat Pass Type ID.
  def test_chain
    ca_key = OpenSSL::PKey::RSA.new(2048)
    ca = certificate("CN=Test WWDR", ca_key, ca_key, nil, ca: true)
    key = OpenSSL::PKey::RSA.new(2048)
    [ ca, certificate("CN=Pass Type ID: pass.example.seuil", key, ca_key, ca), key ]
  end

  def certificate(subject, key, signer_key, issuer, ca: false)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = SecureRandom.random_number(2**64)
    cert.subject = OpenSSL::X509::Name.parse(subject)
    cert.issuer = issuer ? issuer.subject : cert.subject
    cert.public_key = key.public_key
    cert.not_before = 1.day.ago
    cert.not_after = 1.year.from_now
    extensions = OpenSSL::X509::ExtensionFactory.new(issuer || cert, cert)
    cert.add_extension(extensions.create_extension("basicConstraints", ca ? "CA:TRUE" : "CA:FALSE", true))
    cert.sign(signer_key, OpenSSL::Digest.new("SHA256"))
    cert
  end

  def apple_config(wwdr, cert, key) = WalletPass::Apple::Config.new(pass_type_id: "pass.example.seuil", team_id: "TEAM000001",
                                                                     certificate: cert, key: key, wwdr: wwdr)

  def entries(pkpass)
    files = {}
    Zip::File.open_buffer(StringIO.new(pkpass)) { |zip| zip.each { |entry| files[entry.name] = entry.get_input_stream.read } }
    files
  end

  it "assemble un .pkpass signé : manifeste exact, signature PKCS #7 vérifiée, même jeton que le QR, rien en clair" do
    wwdr, cert, key = test_chain
    files = with_tenant(acme) { I18n.with_locale(:fr) { entries(WalletPass::Apple.new(participation, config: apple_config(wwdr, cert, key)).render) } }
    expect(files.keys).to contain_exactly("pass.json", "icon.png", "icon@2x.png", "manifest.json", "signature")
    manifest = JSON.parse(files["manifest.json"])
    expect(manifest).to eq(files.except("manifest.json", "signature").transform_values { |content| Digest::SHA1.hexdigest(content) })

    store = OpenSSL::X509::Store.new.tap { |s| s.add_cert(wwdr) }
    pkcs7 = OpenSSL::PKCS7.new(files["signature"])
    expect(pkcs7.verify([ cert ], store, files["manifest.json"], OpenSSL::PKCS7::BINARY | OpenSSL::PKCS7::DETACHED)).to be(true)
    expect(pkcs7.verify([ cert ], store, files["manifest.json"].sub("}", ",\"x\":1}"), OpenSSL::PKCS7::BINARY | OpenSSL::PKCS7::DETACHED)).to be(false)

    pass = JSON.parse(files["pass.json"])
    token = pass.dig("barcodes", 0, "message")
    expect(QrToken.verify!(token, :arrival).public_id).to eq(participation.public_id)
    expect(pass).to include("passTypeIdentifier" => "pass.example.seuil", "teamIdentifier" => "TEAM000001", "organizationName" => "Acme SA")
    expect(pass.dig("eventTicket", "primaryFields", 0, "value")).to eq("Acme — siège")
    expect(files["pass.json"]).not_to include(participation.public_id, "Curie", "Marie", "marie@radium.example")
  end

  it "signe le JWT Google Wallet (RS256 vérifié) avec le même jeton, sans identifiant en clair" do
    key = OpenSSL::PKey::RSA.new(2048)
    config = WalletPass::Google::Config.new(issuer_id: "3388000000000000000", service_account: "seuil@example.iam.gserviceaccount.com", key: key)
    url = with_tenant(acme) { WalletPass::Google.new(participation, config: config).save_url }
    expect(url).to start_with("https://pay.google.com/gp/v/save/")
    header, claims, signature = url.delete_prefix(WalletPass::Google::SAVE_URL).split(".")
    expect(key.public_key.verify(OpenSSL::Digest.new("SHA256"), Base64.urlsafe_decode64(signature), "#{header}.#{claims}")).to be(true)
    payload = JSON.parse(Base64.urlsafe_decode64(claims))
    expect(payload).to include("aud" => "google", "typ" => "savetowallet", "iss" => "seuil@example.iam.gserviceaccount.com")
    object = payload.dig("payload", "genericObjects", 0)
    expect(QrToken.verify!(object.dig("barcode", "value"), :arrival).public_id).to eq(participation.public_id)
    expect(Base64.urlsafe_decode64(claims)).not_to include(participation.public_id, "Curie", "marie@radium.example")
  end

  it "ne propose aucun lien sans configuration ; le lien signé désigne la participation jusqu'à l'échéance du QR" do
    expect([ described_class.mode(:apple), described_class.mode(:google) ]).to eq(%w[absent absent])
    expect(with_tenant(acme) { described_class.link_token(participation) }).to be_nil
    allow(described_class).to receive(:google_configured?).and_return(true)
    token = with_tenant(acme) { described_class.link_token(participation) }
    expect(described_class.resolve(token)).to eq(participation)
    expect(described_class.resolve("#{token}x")).to be_nil
    with_tenant(acme) { participation.visit.update!(status: "cancelled") }
    expect(described_class.resolve(token)).to be_nil
    with_tenant(acme) { participation.visit.update!(status: "expected") }
    travel_to(with_tenant(acme) { described_class.arrival_expiry(participation) } + 1.minute) # sans bloc (horloge :midday)
    expect(described_class.resolve(token)).to be_nil
  end
end
