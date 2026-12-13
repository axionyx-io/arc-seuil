# frozen_string_literal: true

require "net/http"

# Livraison d'un webhook sortant (INT-08), sous la portée de l'entité de la livraison : POST JSON signé
# (X-Seuil-Signature, X-Seuil-Timestamp, X-Seuil-Event, X-Seuil-Delivery) vers l'URL du point de terminaison. Garde SSRF :
# l'hôte est résolu à chaque envoi et la connexion se fait sur l'adresse vérifiée (pas de second appel DNS qu'un
# attaquant pourrait détourner) ; aucune redirection suivie. Réseau, délai, 408, 429 ou 5xx : reprise (8 essais) ;
# autre refus : échec définitif, journalisé. Jamais le corps de la réponse dans la base ni le journal.
# Signature : sur la cible de requête COMPLÈTE envoyée, chemin ET query (uri.request_uri, « /seuil?token=… ») : la query
# fait partie de ce qui est authentifié ; le récepteur vérifie avec request.fullpath (docs/api.md), comme le webhook
# intranet (INT-05, docs/installation.md). Point de terminaison désactivé pendant les reprises : échec « endpoint_disabled ».
class WebhookDeliveryJob < ApplicationJob
  class Transient < StandardError; end

  queue_as :default

  NETWORK_ERRORS = [ SocketError, Timeout::Error, OpenSSL::SSL::SSLError, EOFError, Errno::ECONNREFUSED, Errno::ECONNRESET,
                     Errno::EHOSTUNREACH, Errno::ENETUNREACH, Errno::ETIMEDOUT, Errno::EPIPE ].freeze

  retry_on Transient, wait: :polynomially_longer, attempts: 8 do |job, error|
    job.send(:fail!, job.arguments.first, error.message.presence || "transient")
  end

  def perform(delivery)
    return unless delivery.status == "queued"

    endpoint = delivery.webhook_endpoint
    return fail!(delivery, "endpoint_disabled") unless endpoint.active

    uri = endpoint.uri
    address = check_dns? ? WebhookEndpoint.safe_addresses(uri).first : nil
    return fail!(delivery, "address_forbidden") if check_dns? && address.nil?

    delivery.increment!(:attempts) # rubocop:disable Rails/SkipsModelValidations
    response = post(uri, address, endpoint.secret, delivery)
    code = response.code.to_i
    return delivery.update!(status: "delivered", delivered_at: Time.current, last_error: nil) if code.between?(200, 299)
    if code >= 500 || [ 408, 429 ].include?(code)
      delivery.update!(last_error: "http_#{code}") # raison visible pendant les reprises
      raise Transient, "http_#{code}"
    end

    fail!(delivery, response.is_a?(Net::HTTPRedirection) ? "redirect_refused" : "http_#{code}")
  rescue *NETWORK_ERRORS => e
    delivery.update!(last_error: e.class.name.demodulize.first(80))
    raise Transient, e.class.name.demodulize
  end

  private

  def check_dns? = WebhookEndpoint.check_dns?

  def post(uri, address, secret, delivery)
    body = JSON.generate(delivery.payload.merge("id" => delivery.public_id))
    request = Webhooks.signed_request(uri, secret, event: delivery.event, delivery_id: delivery.public_id, body: body)
    # Adresse d'entité : jamais le proxy d'environnement (il résoudrait le nom lui-même, reprise DNS) ; connexion sur
    # l'adresse vérifiée, SNI et certificat sur le nom (Seuil::Http, mode :tenant).
    Seuil::Http.start(uri, mode: :tenant, address: address, open_timeout: 5, read_timeout: 10) { |connection| connection.request(request) }
  end

  def fail!(delivery, reason)
    delivery.update!(status: "failed", last_error: reason.to_s.first(80))
    Seuil::Audit.record("webhook.failed", subject: delivery.webhook_endpoint, after: { "event" => delivery.event, "reason" => reason.to_s.first(80) })
  end
end
