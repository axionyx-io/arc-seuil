# frozen_string_literal: true

# Livraison d'un événement à un point de terminaison (INT-08) : charge utile sans donnée personnelle (identifiants
# publics, horodatages, statuts), état « queued » → « delivered » ou « failed », essais comptés, dernière erreur
# (classe ou code HTTP, jamais le corps de la réponse).
class WebhookDelivery < ApplicationRecord
  include TenantScoped
  include HasPublicId

  STATUSES = %w[queued delivered failed].freeze
  KEEP_DAYS = 30 # purgées par RetentionPurge après ce délai (historique de l'écran Webhooks) ; aucune reprise ne dure 30 j

  belongs_to :webhook_endpoint

  validates :event, inclusion: { in: WebhookEndpoint::EVENTS }
  validates :status, inclusion: { in: STATUSES }

  # Échues : terminées, ou restées « queued » sans job (file vidée, restauration) ; 8 essais finissent bien avant 30 j.
  scope :expired, ->(now) { where(updated_at: ...(now - KEEP_DAYS.days)) }
end
