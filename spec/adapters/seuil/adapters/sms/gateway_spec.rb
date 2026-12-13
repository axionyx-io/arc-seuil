# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-12 (passerelle SMS paramétrable : rappels, Wi-Fi, évacuation), NOT-04 (contenu minimal des
# SMS). Fournisseur non choisi (Q6) : connecteur `gateway` sur le contrat config/sms_contract.yml (API Messages de
# Twilio par défaut), prouvé ici contre des réponses figées (WebMock) ; la confirmation réelle reste à faire
# (bin/contract-check sms).
RSpec.describe Seuil::Adapters::Sms::Gateway do
  let(:config) do
    { base_url: "https://sms.acme.example", account: "AC0123", token: "jeton-acme", sender: "+41215550000",
      default_country_code: "41", timeout: 5 }
  end
  let(:adapter) { described_class.new(config: config) }
  let(:messages) { "https://sms.acme.example/2010-04-01/Accounts/AC0123/Messages.json" }

  before do
    stub_request(:post, messages).with(basic_auth: %w[AC0123 jeton-acme])
                                 .to_return(status: 201, body: { sid: "SM42", status: "queued" }.to_json)
    stub_request(:get, %r{/Messages/SM42\.json\z}).to_return(status: 200, body: { sid: "SM42", status: "sent" }.to_json)
    stub_request(:get, "https://sms.acme.example/2010-04-01/Accounts/AC0123.json").to_return(status: 200, body: "{}")
  end

  it_behaves_like "contrat d'interface : verbe HTTP hors liste refusé au chargement", [ :send ]

  it_behaves_like "un adaptateur SMS" do
    before { stub_request(:post, messages).to_return(status: 201, body: { sid: "SM42", status: "sent" }.to_json) }
  end

  it "envoie le numéro au format E.164, l'expéditeur réglé et le texte, en formulaire authentifié" do
    ref = adapter.send_sms(to: "079 123 45 67", body: "Rappel : visite demain chez Acme SA.")
    expect(a_request(:post, messages).with(body: { "To" => "+41791234567", "From" => "+41215550000",
                                                   "Body" => "Rappel : visite demain chez Acme SA." })).to have_been_made
    expect([ ref.id, ref.to, ref.status ]).to eq([ "SM42", "+41791234567", "queued" ])
  end

  it "suit la remise : statuts du fournisseur ramenés à ceux d'Arc Seuil, inconnu si le message n'existe pas" do
    ref = adapter.send_sms(to: "+41791234567", body: "Test")
    expect(adapter.status(ref).status).to eq("sent")
    stub_request(:get, %r{/Messages/SM42\.json\z}).to_return(status: 200, body: { status: "delivered" }.to_json)
    expect(adapter.status(ref).status).to eq("delivered")
    stub_request(:get, %r{/Messages/SM42\.json\z}).to_return(status: 200, body: { status: "undelivered" }.to_json)
    expect(adapter.status(ref).status).to eq("failed")
    stub_request(:get, %r{/Messages/SM42\.json\z}).to_return(status: 404, body: "{}")
    expect(adapter.status(ref).status).to eq("unknown")
  end

  it "refuse avant tout appel un numéro qui ne se ramène pas à E.164, un texte vide ou plus long que deux segments" do
    [ "abc", "12", "+0791234567", "079 12a" ].each do |bad|
      expect { adapter.send_sms(to: bad, body: "x") }.to raise_error(Seuil::Adapters::Sms::Base::Error, "numéro invalide")
    end
    expect { adapter.send_sms(to: "+41791234567", body: "x" * 321) }.to raise_error(Seuil::Adapters::Sms::Base::Error, /trop long/)
    expect(a_request(:post, messages)).not_to have_been_made
  end

  it "met en reprise une panne ou une limite de débit ; refuse définitivement un jeton refusé ou un 4xx, avec le seul code" do
    [ 503, 429 ].each do |code|
      stub_request(:post, messages).to_return(status: code)
      expect { adapter.send_sms(to: "+41791234567", body: "x") }.to raise_error(Seuil::Adapters::Sms::Base::Unavailable)
    end
    stub_request(:post, messages).to_return(status: 401)
    expect { adapter.send_sms(to: "+41791234567", body: "x") }.to raise_error(Seuil::Adapters::Sms::Base::Error, /authentification refusée/) { |e|
      expect(e).not_to be_a(Seuil::Adapters::Sms::Base::Unavailable)
    }
    stub_request(:post, messages).to_return(status: 400, body: { code: 21_211, error_code: 21_211, message: "The 'To' number +41791234567 is not valid" }.to_json)
    expect { adapter.send_sms(to: "+41791234567", body: "x") }.to raise_error(Seuil::Adapters::Sms::Base::Error) { |e|
      expect(e).not_to be_a(Seuil::Adapters::Sms::Base::Unavailable)
      expect(e.message).to eq("passerelle SMS HTTP 400 (code 21211)")
    }
    stub_request(:post, messages).to_return(status: 302, headers: { "Location" => "https://ailleurs.example/" })
    expect { adapter.send_sms(to: "+41791234567", body: "x") }.to raise_error(Seuil::Adapters::Sms::Base::Error, /redirection refusée/)
    stub_request(:post, messages).to_timeout
    expect { adapter.send_sms(to: "+41791234567", body: "x") }.to raise_error(Seuil::Adapters::Sms::Base::Unavailable)
  end

  # Anti-pompage (fraude IRSF, revue sécurité du 13/11) : l'adaptateur refuse lui aussi un indicatif hors liste.
  it "refuse avant tout appel un numéro surtaxé international ou d'un pays hors de la liste permise" do
    [ "+88212345678", "+883 5100 1234 5678", "+675 712 3456", "+1 268 464 1234" ].each do |number|
      expect { adapter.send_sms(to: number, body: "x") }.to raise_error(Seuil::Adapters::Sms::Base::Error, "indicatif non autorisé")
    end
    expect(a_request(:post, messages)).not_to have_been_made
    adapter.send_sms(to: "+423 235 12 34", body: "x") # Liechtenstein, permis par défaut
    restricted = described_class.new(config: config.merge(allowed_country_codes: %w[33]))
    expect { restricted.send_sms(to: "+41791234567", body: "x") }
      .to raise_error(Seuil::Adapters::Sms::Base::Error, "indicatif non autorisé")
  end

  it "ne journalise ni le numéro, ni le texte, ni le jeton" do
    logged = []
    allow(Rails.logger).to receive(:info) { |line| logged << line }
    adapter.send_sms(to: "+41791234567", body: "Code Wi-Fi 4815")
    expect(logged.join).to include("sms.call", "%{account}", "201")
    expect(logged.join).not_to include("41791234567", "4815", "jeton-acme")
  end

  it "se dit « contrat NON vérifié » tant que le contrat n'est pas confirmé, et refuse le HTTP en clair ou un réglage manquant" do
    expect([ adapter.mode, adapter.label ]).to eq([ "unverified", "gateway-unverified" ])
    expect(described_class.new(config: config, contract: described_class.contract.merge(verified: true)).mode).to eq("real")
    expect { described_class.new(config: config.merge(base_url: "http://sms.acme.example")) }.to raise_error(ArgumentError, /HTTPS/)
    %i[token sender account].each do |key|
      expect { described_class.new(config: config.merge(key => "")) }.to raise_error(ArgumentError, /#{key}/)
    end
  end

  it "suit un autre fournisseur par le seul contrat (jeton Bearer, corps JSON)" do
    contract = described_class.contract.deep_dup
    contract[:auth] = { scheme: "bearer" }
    contract[:send] = contract[:send].merge(path: "/v1/sms", encoding: "json", fields: { to: "recipient", from: "originator", body: "text" },
                                            id_field: "id", status_field: "state")
    stub = stub_request(:post, "https://sms.acme.example/v1/sms")
           .with(headers: { "Authorization" => "Bearer jeton-acme", "Content-Type" => "application/json" },
                 body: { recipient: "+41791234567", originator: "+41215550000", text: "x" }.to_json)
           .to_return(status: 200, body: { id: "m-1", state: "accepted" }.to_json)
    ref = described_class.new(config: config.merge(account: nil), contract: contract).send_sms(to: "+41 79 123 45 67", body: "x")
    expect(stub).to have_been_made
    expect([ ref.id, ref.status ]).to eq([ "m-1", "queued" ])
  end
end
