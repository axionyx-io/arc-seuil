# frozen_string_literal: true

# Destinataire figé d'un SMS d'évacuation (URG-07) : un passage présent au moment de l'envoi, sous la portée de l'entité
# du visiteur. pending → sending → sent | failed ; une ligne « failed » peut être renvoyée, jamais une ligne « sent ».
class EvacuationSms < ApplicationRecord
  self.table_name = "evacuation_sms"
  include TenantScoped

  STATUSES = %w[pending sending sent failed].freeze

  belongs_to :evacuation
  belongs_to :check_in
  belongs_to :notification, optional: true

  validates :status, inclusion: { in: STATUSES }

  # L'évacuation couvre toutes les entités du site (Q-L2-2) : la ligne appartient à l'entité du VISITEUR (son SMS, sa
  # passerelle), l'évacuation peut avoir été lancée par une autre entité DU MÊME SITE. Même exception que RollCallMark,
  # vérifiée par CrossTenant::Emergency.freeze_sms_list! (passages présents de ce site seulement) ; relecture humaine.
  def validate_tenant_association?(association)
    association.name != :evacuation && super
  end
end
