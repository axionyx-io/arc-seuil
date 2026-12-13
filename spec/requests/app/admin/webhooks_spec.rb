# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-08 (API REST + webhooks signés HMAC sur visite créée, modifiée, annulée, arrivée, départ) :
# réglage par l'administrateur (secret montré une fois, garde contre les adresses internes), émission aux bons moments,
# livraison signée et vérifiable, reprises, sans donnée personnelle, sans fuite entre entités.
RSpec.describe "Webhooks sortants (INT-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:hook_url) { "https://hooks.acme.example/seuil" }

  before do
    map_groups!(acme)
    allow(WebhookEndpoint).to receive(:safe_addresses).and_call_original
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ]) # adresse publique de documentation
  end

  def endpoint(tenant = acme, events: WebhookEndpoint::EVENTS, url: hook_url)
    with_tenant(tenant) { WebhookEndpoint.create!(url: url, secret: "secret-#{tenant.slug}", events: events) }
  end

  it "crée un point de terminaison, montre le secret une seule fois, journalise, et refuse les adresses internes et le HTTP" do
    sign_in("b.keller")
    post "/app/admin/webhooks", params: { webhook: { url: hook_url, events: %w[visit.created check_in.arrived] } }, as: :json
    expect(response).to have_http_status(:created)
    expect(response.parsed_body.dig("webhook", "secret")).to match(/\A\h{64}\z/)
    get "/app/admin/webhooks", as: :json
    expect(response.body).not_to include(with_tenant(acme) { WebhookEndpoint.sole.secret })
    expect(with_tenant(acme) { AuditEvent.find_by!(action: "webhook.created").after_data }).to include("host" => "hooks.acme.example")

    allow(Resolv).to receive(:getaddresses).and_return([ "169.254.169.254" ]) # métadonnées de l'hébergeur
    post "/app/admin/webhooks", params: { webhook: { url: "https://metadata.example/", events: [ "visit.created" ] } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    allow(Resolv).to receive(:getaddresses).and_return([ "127.0.0.1" ])
    post "/app/admin/webhooks", params: { webhook: { url: "https://localhost/", events: [ "visit.created" ] } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ])
    post "/app/admin/webhooks", params: { webhook: { url: "http://hooks.acme.example/", events: [ "visit.created" ] } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    post "/app/admin/webhooks", params: { webhook: { url: hook_url, events: [ "visit.inconnu" ] } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "réserve les webhooks à l'administrateur de l'entité" do
    sign_in("a.martin")
    get "/app/admin/webhooks", as: :json
    expect(response.status).to be_in([ 403, 404 ])
  end

  it "livre un POST signé et vérifiable, sans donnée personnelle, à l'arrivée d'un visiteur" do
    endpoint
    captured = nil
    stub = stub_request(:post, hook_url).with { |req| captured = req }.to_return(status: 204)
    with_tenant(acme) do
      visit = create(:visit, site: site, status: "arrived")
      check_in = create(:check_in, visit: visit, site: site, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      ArrivalRecorder.after_arrival!(check_in)
      WebhookDeliveryJob.perform_now(WebhookDelivery.sole)
      expect(stub).to have_been_requested.once
      body = captured.body
      timestamp = captured.headers["X-Seuil-Timestamp"]
      expect(captured.headers["X-Seuil-Signature"]).to eq(Webhooks.signature("secret-acme", timestamp, "/seuil", body))
      expect(captured.headers["X-Seuil-Event"]).to eq("check_in.arrived")
      expect(JSON.parse(body)).to include("event" => "check_in.arrived", "tenant" => acme.public_id)
      expect(JSON.parse(body).dig("data", "check_in", "id")).to eq(check_in.public_id)
      expect(body).not_to include("Curie", "Marie", "radium")
      expect(WebhookDelivery.sole).to have_attributes(status: "delivered", attempts: 1)
    end
  end

  it "émet à la création, la modification et l'annulation d'une visite, seulement pour les événements choisis" do
    endpoint(events: %w[visit.created visit.cancelled])
    sign_in("a.martin")
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: 2.days.from_now.strftime("%Y-%m-%d 10:00") },
                                  visitors: [ { last_name: "Curie" } ] }, as: :json
    visit_id = response.parsed_body.dig("visit", "public_id")
    patch "/app/visits/#{visit_id}", params: { visit: { purpose: "Autre motif" } }, as: :json
    delete "/app/visits/#{visit_id}", as: :json
    expect(with_tenant(acme) { WebhookDelivery.order(:id).pluck(:event) }).to eq(%w[visit.created visit.cancelled])
  end

  it "reprend une panne (5xx), abandonne un refus (4xx) ou une redirection, journalisé, et ne livre jamais à une adresse devenue interne" do
    endpoint
    delivery = with_tenant(acme) { WebhookEndpoint.sole.deliveries.create!(event: "visit.created", payload: { "event" => "visit.created" }) }
    stub_request(:post, hook_url).to_return(status: 503)
    with_tenant(acme) do
      expect { WebhookDeliveryJob.perform_now(delivery) }.not_to raise_error # mis en reprise par retry_on
      expect(delivery.reload).to have_attributes(status: "queued", attempts: 1)
      stub_request(:post, hook_url).to_return(status: 302, headers: { "Location" => "http://169.254.169.254/" })
      WebhookDeliveryJob.perform_now(delivery)
      expect(delivery.reload).to have_attributes(status: "failed", last_error: "redirect_refused")
      other = WebhookEndpoint.sole.deliveries.create!(event: "visit.created", payload: { "event" => "visit.created" })
      allow(Resolv).to receive(:getaddresses).and_return([ "10.0.0.5", "127.0.0.1" ]) # rebond DNS vers le serveur lui-même
      WebhookDeliveryJob.perform_now(other)
      expect(other.reload).to have_attributes(status: "failed", last_error: "address_forbidden")
      expect(AuditEvent.where(action: "webhook.failed").count).to eq(2)
    end
  end

  it "ne livre jamais l'événement d'une entité au point de terminaison d'une autre" do
    endpoint(globex, url: "https://hooks.globex.example/seuil")
    stub_request(:post, /hooks\.globex\.example/)
    with_tenant(acme) do
      check_in = create(:check_in, visit: create(:visit, site: site, status: "arrived"), site: site)
      ArrivalRecorder.after_arrival!(check_in)
    end
    expect(with_tenant(globex) { WebhookDelivery.count }).to eq(0)
  end

  # G5 du 13/11 (MEDIUM 1) : une adresse IPv4 portée par une IPv6, et les plages réservées, sont refusées.
  it "refuse le bouclage, les métadonnées et les plages réservées, y compris sous une forme IPv6" do
    %w[::ffff:127.0.0.1 ::ffff:169.254.169.254 ::127.0.0.1 64:ff9b::a9fe:a9fe 240.0.0.1 255.255.255.255 192.0.0.8 198.18.0.1
       100.64.0.1 0.0.0.0 ::1 fe80::1 ff02::1 64:ff9b:1::a9fe:a9fe 2002:7f00:1::1 2001:db8::1].each do |address|
      allow(Resolv).to receive(:getaddresses).and_return([ address ])
      expect(WebhookEndpoint.safe_addresses(URI(hook_url))).to eq([]), address
    end
    allow(Resolv).to receive(:getaddresses).and_return([ "::ffff:203.0.113.10" ])
    expect(WebhookEndpoint.safe_addresses(URI(hook_url))).to eq([ "203.0.113.10" ]) # connexion sur l'IPv4 désignée
  end

  # G5 du 13/11 (MEDIUM 2) : adresses privées refusées par défaut (en Cloud : nos services internes, réseaux Docker).
  it "refuse les adresses privées par défaut, et ne les accepte qu'avec le réglage ou la liste d'hôtes" do
    %w[10.0.0.5 172.18.0.2 192.168.1.10 fd00::5].each do |address|
      allow(Resolv).to receive(:getaddresses).and_return([ address ])
      expect(WebhookEndpoint.safe_addresses(URI(hook_url))).to eq([]), address
    end
    allow(Resolv).to receive(:getaddresses).and_return([ "10.0.0.5" ])
    webhooks = Seuil.config[:webhooks]
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:webhooks, :allow_private).and_return(true)
    expect(WebhookEndpoint.safe_addresses(URI(hook_url))).to eq([ "10.0.0.5" ])
    allow(Seuil.config).to receive(:dig).with(:webhooks, :allow_private).and_return(false)
    allow(Seuil.config).to receive(:dig).with(:webhooks, :allowed_hosts).and_return("hooks.acme.example")
    expect(WebhookEndpoint.safe_addresses(URI(hook_url))).to eq([ "10.0.0.5" ])
    expect(WebhookEndpoint.safe_addresses(URI("https://autre.acme.example/"))).to eq([])
    expect(webhooks).to include(allow_private: false) # défaut de la configuration
  end

  it "ne coupe jamais la résolution DNS en production" do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:webhooks, :check_dns).and_return(false)
    expect(WebhookEndpoint.check_dns?).to be(false)
    allow(Rails.env).to receive(:production?).and_return(true)
    expect(WebhookEndpoint.check_dns?).to be(true)
  end
end
