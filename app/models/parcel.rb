# frozen_string_literal: true

# Colis reçu à l'accueil pour un collaborateur de l'entité (OPT-01, CDC §5.9) : la réception l'enregistre
# (transporteur, référence d'envoi chiffrée, photo de l'étiquette en option), le destinataire est prévenu par e-mail
# puis relancé tant qu'il ne l'a pas retiré (ParcelReminder), et la remise se fait contre signature au poste d'accueil
# (image ré-encodée par SignaturePng, empreinte figée) ou se clôt par un retour au transporteur. Purgé selon la règle
# de conservation « parcels » (RetentionPurge) une fois clos.
class Parcel < ApplicationRecord
  include TenantScoped
  include HasPublicId

  STATUSES = %w[awaiting collected returned].freeze
  # Relances au plus (après l'avis de réception) ; au-delà, le colis reste affiché « à retirer » à la réception.
  MAX_REMINDERS = 3
  LABEL_MAX_BYTES = 5.megabytes # sous le plafond des requêtes (Seuil::BodyLimit, 6 Mo)
  LABEL_MAX_SIDE = 1600

  encrypts :reference, :collector_name

  belongs_to :site
  belongs_to :recipient_user, class_name: "User"
  belongs_to :received_by, class_name: "User", optional: true
  belongs_to :closed_by, class_name: "User", optional: true
  has_one_attached :label_photo, dependent: :purge
  has_one_attached :signature, dependent: :purge

  validates :carrier, presence: true, length: { maximum: 60 }
  validates :reference, length: { maximum: 120 }
  validates :collector_name, length: { maximum: 120 }
  validates :status, inclusion: { in: STATUSES }
  validates :received_at, presence: true
  validates :signature_sha256, format: { with: /\A\h{64}\z/ }, allow_nil: true
  validate { errors.add(:site, :invalid) if site && tenant && !site.tenants.exists?(id: tenant.id) }

  scope :awaiting, -> { where(status: "awaiting") }
  scope :closed, -> { where.not(status: "awaiting") }

  def awaiting? = status == "awaiting"
end
