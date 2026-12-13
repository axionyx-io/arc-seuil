# frozen_string_literal: true

# Envoi du SMS d'évacuation à la liste figée (URG-07), hors du verrou du site : l'appel nominal n'attend jamais. Job
# global (les destinataires relèvent de plusieurs entités) ; tout passe par CrossTenant::Emergency (exception nommée).
class EvacuationSmsJob < ApplicationJob
  tenant_optional!
  # Sécurité des personnes : file dédiée et prioritaire (config/queue.yml), jamais derrière les rappels ou les webhooks.
  queue_as :critical
  queue_with_priority 0

  def perform(evacuation_id)
    CrossTenant::Emergency.deliver_sms!(evacuation_id)
  end
end
