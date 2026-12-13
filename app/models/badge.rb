# frozen_string_literal: true

# Badge temporaire émis dans le contrôle d'accès à l'arrivée et désactivé au départ ou à échéance (REC-05/06).
# États : pending (à émettre) → issued (actif) → deactivating (retrait demandé) → deactivated ; failed : le dernier
# appel a échoué, la file de reprise relance (BadgeLifecycle). `adapter` dit quel système l'a émis : « fake » ou
# « …-simulator » sont des simulations, jamais présentées comme un badge réel.
class Badge < ApplicationRecord
  include TenantScoped

  SYNC_STATES = %w[pending issued deactivating deactivated failed].freeze
  # badge_mode (V2-13) : émission annulée quand l'entité quitte le mode « exos » (jamais émise, aucun appel au système).
  REVOKE_REASONS = %w[departure expired manual badge_mode].freeze

  belongs_to :check_in

  validates :sync_state, inclusion: { in: SYNC_STATES }
  validates :attempts, numericality: { greater_than_or_equal_to: 0 }
  validates :revoke_reason, inclusion: { in: REVOKE_REASONS }, allow_nil: true
  validates :access_profile, presence: true, length: { maximum: 64 }, format: { with: /\A[\w.:-]+\z/ }, on: :create

  scope :to_sync, -> { where(sync_state: %w[pending failed deactivating]) }

  def revoke_requested?
    revoke_requested_at.present?
  end

  # Le badge ouvre-t-il (peut-être) encore des portes ? Émis, ou en cours de retrait, ou en échec de retrait.
  def possibly_active?
    external_ref.present? && sync_state != "deactivated"
  end

  # Émission annulée au passage de l'entité en mode « numéro » (V2-13), jamais faite : rien n'a été émis ni désactivé.
  def cancelled_issuance?
    revoke_reason == "badge_mode" && external_ref.blank?
  end

  def simulated?
    adapter == "fake" || adapter.to_s.end_with?("-simulator")
  end

  # « simulated », « unverified » (contrat du connecteur non vérifié) ou « real » (G5 PC2).
  def mode
    return "simulated" if simulated?

    adapter.to_s.end_with?("-unverified") ? "unverified" : "real"
  end
end
