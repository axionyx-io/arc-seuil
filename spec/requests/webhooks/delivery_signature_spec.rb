# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-08 (webhooks signés HMAC) : la signature couvre la cible de requête complète (chemin ET query,
# décision Axionyx du 13/11) et se vérifie exactement comme docs/api.md le montre (request.fullpath de Rails) ; une
# vérification par request.path (sans query) échoue ; reprises : raison visible, point désactivé et 8 essais épuisés
# arrêtent la livraison, journalisé (revue review_int08_audit du 13/11, MEDIUM et LOW).
RSpec.describe "Webhooks sortants : signature et fin des reprises (INT-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  # Un seul paramètre : WebMock réordonne les paramètres de la requête capturée (artefact du stub, pas de Net::HTTP).
  let(:hook_url) { "https://hooks.acme.example/seuil?token=abc" }

  before { allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ]) } # adresse publique de documentation

  def delivery(url: hook_url)
    with_tenant(acme) do
      endpoint = WebhookEndpoint.create!(url: url, secret: "secret-acme", events: WebhookEndpoint::EVENTS)
      endpoint.deliveries.create!(event: "visit.created", payload: { "event" => "visit.created" })
    end
  end

  # Le récepteur Rails de docs/api.md, rejoué sur la requête reçue : cible = request.fullpath.
  def verified_as_documented?(captured, target: :fullpath)
    env = Rack::MockRequest.env_for(captured.uri.to_s, method: "POST", input: captured.body)
    request = ActionDispatch::Request.new(env)
    timestamp = captured.headers["X-Seuil-Timestamp"]
    expected = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", "secret-acme", "#{timestamp}.POST.#{request.public_send(target)}.#{request.raw_post}")
    ActiveSupport::SecurityUtils.secure_compare(expected, captured.headers["X-Seuil-Signature"])
  end

  it "signe le chemin ET la query d'une URL à paramètres, vérifiable par request.fullpath comme dans la documentation" do
    captured = nil
    stub_request(:post, hook_url).with { |req| captured = req }.to_return(status: 204)
    with_tenant(acme) { WebhookDeliveryJob.perform_now(delivery) }
    expect(captured.uri.request_uri).to eq("/seuil?token=abc")
    expect(verified_as_documented?(captured)).to be(true)
    expect(verified_as_documented?(captured, target: :path)).to be(false) # request.path retire la query : refus
    expect(File.read(Rails.root.join("docs/api.md"))).to include("request.fullpath")
  end

  it "signe « / » pour une URL sans chemin" do
    captured = nil
    stub_request(:post, "https://hooks.acme.example/").with { |req| captured = req }.to_return(status: 204)
    with_tenant(acme) { WebhookDeliveryJob.perform_now(delivery(url: "https://hooks.acme.example")) }
    timestamp = captured.headers["X-Seuil-Timestamp"]
    expect(captured.headers["X-Seuil-Signature"]).to eq(Webhooks.signature("secret-acme", timestamp, "/", captured.body))
  end

  it "montre la raison d'une reprise, puis arrête une livraison dont le point a été désactivé, journalisé" do
    stub_request(:post, hook_url).to_return(status: 503)
    pending_delivery = delivery
    with_tenant(acme) do
      WebhookDeliveryJob.perform_now(pending_delivery) # mis en reprise par retry_on
      expect(pending_delivery.reload).to have_attributes(status: "queued", last_error: "http_503")
      pending_delivery.webhook_endpoint.update!(active: false)
      WebhookDeliveryJob.perform_now(pending_delivery)
      expect(pending_delivery.reload).to have_attributes(status: "failed", last_error: "endpoint_disabled", attempts: 1)
      expect(AuditEvent.where(action: "webhook.failed").sole.after_data).to include("reason" => "endpoint_disabled")
    end
  end

  it "abandonne après le 8e essai en échec, journalisé avec la dernière raison" do
    stub_request(:post, hook_url).to_return(status: 502)
    failing = delivery
    with_tenant(acme) do
      job = WebhookDeliveryJob.new(failing)
      job.exception_executions = { "[WebhookDeliveryJob::Transient]" => 7 } # 7 essais déjà repris
      job.perform_now
      expect(failing.reload).to have_attributes(status: "failed", last_error: "http_502")
      expect(AuditEvent.where(action: "webhook.failed").sole.after_data).to include("reason" => "http_502")
    end
  end

  # Relecture sécurité v0-v2 (LOW-5) : un proxy d'environnement (HTTPS_PROXY) recevrait le NOM et le résoudrait
  # lui-même, ce qui rouvre la reprise DNS que l'adresse vérifiée ferme. La livraison ne passe jamais par un proxy.
  it "ne passe jamais par le proxy d'environnement et se connecte sur l'adresse vérifiée" do
    stub_request(:post, hook_url).to_return(status: 200)
    connections = []
    allow(Net::HTTP).to receive(:new).and_wrap_original { |original, *args| original.call(*args).tap { |http| connections << http } }
    proxies = %w[http_proxy https_proxy HTTP_PROXY HTTPS_PROXY].to_h { |name| [ name, "http://proxy.interne.example:3128" ] }
    stub_const("ENV", ENV.to_h.merge(proxies))
    with_tenant(acme) { WebhookDeliveryJob.perform_now(delivery) }
    expect(connections.size).to eq(1)
    expect([ connections.sole.proxy?, connections.sole.ipaddr ]).to eq([ false, WebhookEndpoint.safe_addresses(URI(hook_url)).first ])
  end
end
