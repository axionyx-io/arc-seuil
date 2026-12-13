# frozen_string_literal: true

# Tâche de l'intervenant (checklist sécurité, EPI requis), confirmée au kiosque ou par lien (VIS-11).
class Task < ApplicationRecord
  include TenantScoped

  KINDS = %w[checklist ppe].freeze
  CONFIRMED_VIAS = %w[kiosk link desk].freeze

  belongs_to :visit
  belongs_to :visitor, optional: true # la personne qui confirme (G5 PC2 lot 3)

  validates :label_i18n, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :confirmed_via, inclusion: { in: CONFIRMED_VIAS }, allow_nil: true

  def confirmed?
    confirmed_at.present?
  end
end
