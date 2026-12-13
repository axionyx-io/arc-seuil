# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-08. (ordre d'Axionyx du 28/11, lot C) : « Vérifier la signature » de
# l'écran Webhooks construit l'envoi signé d'un ping avec le code des livraisons et le vérifie comme le guide de l'API ;
# le vérificateur refuse un corps modifié, une autre cible et un horodatage de plus de 5 minutes ; jamais le secret
# dans la réponse, aucune livraison créée.
RSpec.describe "Webhooks : essai de signature (INT-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:secret) { WebhookEndpoint.generate_secret }
  let!(:endpoint) do
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ])
    with_tenant(acme) { WebhookEndpoint.create!(url: "https://hooks.acme.example/seuil?token=abc", events: %w[visit.created], secret: secret) }
  end

  before { map_groups!(acme) }

  it "vérifie l'envoi d'essai sur la cible complète, sans montrer le secret ni créer de livraison" do
    sign_in("b.keller")
    post "/app/admin/webhooks/#{endpoint.public_id}/check_signature", as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("verified" => true, "target" => "/seuil?token=abc")
    expect(response.parsed_body["headers"]).to include("X-Seuil-Event" => "ping", "X-Seuil-Signature" => start_with("sha256="))
    expect(JSON.parse(response.parsed_body["body"])).to include("event" => "ping", "data" => {})
    expect(response.body).not_to include(secret)
    expect(with_tenant(acme) { WebhookDelivery.count }).to eq(0)
  end

  it "le vérificateur refuse un corps modifié, une autre cible et un horodatage périmé" do
    uri = URI("https://hooks.acme.example/seuil?token=abc")
    signed = -> { Webhooks.signed_request(uri, secret, event: "ping", delivery_id: "d1", body: '{"a":1}') }
    expect(Webhooks.verified?(signed.call, secret)).to be(true)
    tampered = signed.call.tap { |r| r.body = '{"a":2}' }
    expect(Webhooks.verified?(tampered, secret)).to be(false)
    other = Webhooks.signed_request(URI("https://hooks.acme.example/seuil"), secret, event: "ping", delivery_id: "d1", body: '{"a":1}')
    other["X-Seuil-Signature"] = signed.call["X-Seuil-Signature"]
    expect(Webhooks.verified?(other, secret)).to be(false)
    expect(Webhooks.verified?(signed.call, secret, now: 6.minutes.from_now)).to be(false)
    expect(Webhooks.verified?(signed.call, "autre-secret")).to be(false)
  end
end
