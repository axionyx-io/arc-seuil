# frozen_string_literal: true

module App
  module Admin
    # Webhooks sortants de l'entité (INT-08), pour l'administrateur : points de terminaison (URL HTTPS, événements),
    # secret de signature montré UNE fois à la création (ou à son renouvellement), désactivation, suppression, essai,
    # et les 20 dernières livraisons (événement, état, essais, erreur). Chaque changement est journalisé.
    class WebhooksController < BaseController
      before_action { authorize current_tenant, :settings? }

      def index
        endpoints = WebhookEndpoint.order(:created_at).to_a
        deliveries = WebhookDelivery.includes(:webhook_endpoint).order(id: :desc).limit(20)
        render json: { webhooks: endpoints.map { |e| endpoint_json(e) }, events: WebhookEndpoint::EVENTS,
                       deliveries: deliveries.map { |d| delivery_json(d) } }
      end

      def create
        secret = WebhookEndpoint.generate_secret
        endpoint = WebhookEndpoint.create!(endpoint_params.merge(secret: secret))
        Seuil::Audit.record("webhook.created", subject: endpoint, after: { "host" => endpoint.uri.host, "events" => endpoint.events })
        render json: { webhook: endpoint_json(endpoint).merge(secret: secret) }, status: :created
      end

      def update
        endpoint = WebhookEndpoint.find_by_public_id!(params[:id])
        endpoint.update!(endpoint_params)
        secret = nil
        if ActiveModel::Type::Boolean.new.cast(params[:rotate_secret])
          secret = WebhookEndpoint.generate_secret
          endpoint.update!(secret: secret)
        end
        changed = endpoint.saved_changes.keys - %w[updated_at]
        Seuil::Audit.record("webhook.updated", subject: endpoint, after: { "fields" => changed.map { |k| k == "secret" ? "secret" : k } })
        render json: { webhook: endpoint_json(endpoint).merge(secret ? { secret: secret } : {}) }
      end

      def destroy
        endpoint = WebhookEndpoint.find_by_public_id!(params[:id])
        Seuil::Audit.record("webhook.deleted", subject: endpoint, before: { "host" => endpoint.uri.host })
        endpoint.destroy!
        head :no_content
      end

      # Essai « Vérifier la signature » (INT-08) : la requête qu'une livraison enverrait (événement
      # « ping », sans donnée), construite par le même code que WebhookDeliveryJob, puis passée au vérificateur du guide
      # (Webhooks.verified?). Rien ne part sur le réseau, aucune livraison n'est créée ; jamais le secret dans la réponse.
      def check_signature
        endpoint = WebhookEndpoint.find_by_public_id!(params[:id])
        id = SecureRandom.uuid
        body = JSON.generate({ event: "ping", occurred_at: Time.current.utc.iso8601, tenant: current_tenant.public_id, data: {}, id: id })
        request = Webhooks.signed_request(endpoint.uri, endpoint.secret, event: "ping", delivery_id: id, body: body)
        headers = %w[X-Seuil-Event X-Seuil-Delivery X-Seuil-Timestamp X-Seuil-Signature].index_with { |name| request[name] }
        render json: { verified: Webhooks.verified?(request, endpoint.secret), target: request.path, headers: headers, body: body }
      end

      private

      def endpoint_params
        permitted = params.expect(webhook: [ :url, :active, { events: [] } ])
        permitted[:events] = Array(permitted[:events]).map(&:to_s) if permitted.key?(:events)
        permitted
      end

      def endpoint_json(endpoint)
        { id: endpoint.public_id, url: endpoint.url, events: endpoint.events, active: endpoint.active, created_at: endpoint.created_at.iso8601 }
      end

      def delivery_json(delivery)
        { id: delivery.public_id, webhook: delivery.webhook_endpoint.public_id, event: delivery.event, status: delivery.status,
          attempts: delivery.attempts, error: delivery.last_error, at: delivery.created_at.iso8601 }
      end
    end
  end
end
