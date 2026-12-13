# frozen_string_literal: true

require "net/http"

# Émission des webhooks sortants (INT-08) : à la création, la modification, l'annulation d'une visite, à l'arrivée et au
# départ d'un visiteur, une livraison par point de terminaison actif de l'entité abonné à l'événement, remise en job
# (WebhookDeliveryJob). Charge utile minimale, sans donnée personnelle (l'API publique ne relit ni visite ni
# passage). Jamais pendant un aperçu (ADM-08). Appelé sous la portée de l'entité, après la transaction métier.
# Les écritures communes (VisitBooking, VisitRecurrence, ArrivalRecorder.walk_in!) passent par emit_after_commit! :
# l'événement part une fois TOUTES les transactions ouvertes validées, jamais pour une écriture annulée.
module Webhooks
  module_function

  # Émission différée à la validation des transactions ouvertes (immédiate s'il n'y en a aucune), sous la portée de
  # l'entité courante, capturée maintenant.
  def emit_after_commit!(event, record)
    return if Current.preview?

    tenant = ActsAsTenant.current_tenant
    ActiveRecord.after_all_transactions_commit { ActsAsTenant.with_tenant(tenant) { emit!(event, record) } }
  end

  # Isolé : l'écriture métier est déjà faite ; un échec de l'émission (base, file) ne casse ni la réponse ni les autres
  # effets. Journalisé sans donnée personnelle (événement, identifiant public, classe de l'erreur).
  def emit!(event, record)
    return if Current.preview?

    endpoints = WebhookEndpoint.active.select { |endpoint| endpoint.subscribed?(event) }
    return if endpoints.empty?

    payload = { event: event, occurred_at: Time.current.utc.iso8601, tenant: ActsAsTenant.current_tenant.public_id, data: data_for(record) }
    endpoints.each do |endpoint|
      delivery = endpoint.deliveries.create!(event: event, payload: payload)
      WebhookDeliveryJob.perform_later(delivery)
    end
  rescue StandardError => e
    Rails.logger.error({ event: "webhook.emit_failed", webhook_event: event, subject: record.try(:public_id), error: e.class.name }.to_json)
    nil
  end

  def data_for(record)
    case record
    when Visit
      { visit: { id: record.public_id, site: record.site.public_id, status: record.status, scheduled_at: record.scheduled_at.utc.iso8601,
                 ends_at: record.ends_at.utc.iso8601, visitors: record.visit_visitors.size } }
    when CheckIn
      { check_in: { id: record.public_id, visit: record.visit.public_id, site: record.site.public_id, origin: record.origin,
                    arrived_at: record.arrived_at.utc.iso8601, left_at: record.left_at&.utc&.iso8601 } }
    else
      raise ArgumentError, "objet non pris en charge"
    end
  end

  # Signature : HMAC-SHA256 de « horodatage.POST.chemin?query.corps » (même schéma que le webhook intranet, INT-05) ;
  # `path` est la cible de requête complète, query comprise (request.fullpath côté récepteur Rails).
  def signature(secret, timestamp, path, body)
    "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{timestamp}.POST.#{path}.#{body}")}"
  end

  # Requête signée d'une livraison (WebhookDeliveryJob) ou de l'essai « Vérifier la signature » :
  # un seul endroit construit les en-têtes et la signature, sur la cible complète (chemin et query).
  def signed_request(uri, secret, event:, delivery_id:, body:, timestamp: Time.current.to_i.to_s)
    request = Net::HTTP::Post.new(uri)
    request["Content-Type"] = "application/json"
    request["User-Agent"] = "Arc-Seuil-Webhooks/1"
    request["X-Seuil-Event"] = event
    request["X-Seuil-Delivery"] = delivery_id
    request["X-Seuil-Timestamp"] = timestamp
    request["X-Seuil-Signature"] = signature(secret, timestamp, uri.request_uri, body) # = request.path de Net::HTTP
    request.body = body
    request
  end

  # Vérification côté récepteur, telle que docs/api.md la décrit (« Exemple de récepteur ») : horodatage de moins de
  # 5 minutes, HMAC-SHA256 de « horodatage.POST.cible.corps » sur le corps BRUT et la cible reçue, comparaison en temps
  # constant. Sert l'essai de l'écran Webhooks ; ne relit jamais la signature calculée à l'envoi.
  def verified?(request, secret, now: Time.current)
    timestamp = request["X-Seuil-Timestamp"].to_s
    expected = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{timestamp}.POST.#{request.path}.#{request.body}")}"
    (now.to_i - timestamp.to_i).abs <= 300 && ActiveSupport::SecurityUtils.secure_compare(expected, request["X-Seuil-Signature"].to_s)
  end
end
