# frozen_string_literal: true

require "rails_helper"

# Les request specs de spec/requests/api écrivent la description OpenAPI 3 (rswag) :
#   bin/rails rswag:specs:swaggerize   → swagger/v1/openapi.yaml (servi sur /api-docs, lu par /api/docs)
RSpec.configure do |config|
  config.openapi_root = Rails.root.join("swagger").to_s
  config.openapi_format = :yaml
  config.openapi_specs = {
    "v1/openapi.yaml" => {
      openapi: "3.0.3",
      info: {
        title: "Arc Seuil API",
        version: "v1",
        description: "API publique d'Arc Seuil, gestion des visiteurs. Jeton d'entité en en-tête Authorization: Bearer <jeton>."
      },
      paths: {},
      servers: [ { url: "https://{host}", variables: { host: { default: "seuil.example" } } } ],
      components: {
        schemas: {
          WebhookEvent: {
            type: :object, required: %w[id event occurred_at tenant data],
            properties: { id: { type: :string, description: "Identifiant de livraison (X-Seuil-Delivery)" }, event: { type: :string },
                          occurred_at: { type: :string, format: "date-time" }, tenant: { type: :string },
                          data: { type: :object, description: "visit { id, site, status, scheduled_at, ends_at, visitors } ou " \
                                                                 "check_in { id, visit, site, origin, arrived_at, left_at } ; aucune donnée personnelle" } }
          }
        },
        securitySchemes: {
          bearer: { type: :http, scheme: :bearer, description: "Jeton d'API propre à une entité (portées read, write)" }
        }
      },
      security: [ { bearer: [] } ],
      # Webhooks sortants (INT-08) : extension x-webhooks (OpenAPI 3.0 ; lue par Redoc), détail dans docs/api.md.
      "x-webhooks": %w[visit.created visit.updated visit.cancelled check_in.arrived check_in.left].to_h do |event|
        [ event, { post: { summary: "Événement #{event} (POST signé : X-Seuil-Signature, X-Seuil-Timestamp)",
                           requestBody: { content: { "application/json": { schema: { "$ref": "#/components/schemas/WebhookEvent" } } } },
                           responses: { "2XX": { description: "Reçu" } } } } ]
      end
    }
  }
end
