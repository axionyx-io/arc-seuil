# frozen_string_literal: true

# Signature graphique d'un règlement par un visiteur, avec expiration ; pas de nouvelle signature tant que la
# précédente est valide (KIO-05, VIS-05). Preuve intangible (relecture b09) : ajout seul (lecture seule une fois
# enregistrée, suppression refusée ici et par trigger SQL), empreintes figées du texte signé dans la langue
# affichée (policy_sha256) et de l'image (image_sha256).
class Signature < ApplicationRecord
  include TenantScoped

  VIAS = %w[kiosk link desk].freeze

  belongs_to :visitor
  belongs_to :policy
  belongs_to :check_in, optional: true
  has_one_attached :image

  validates :policy_version, :signed_at, :expires_at, presence: true
  validates :policy_sha256, :image_sha256, format: { with: /\A\h{64}\z/ }, on: :create
  validates :locale, inclusion: { in: Tenant::SUPPORTED_LOCALES }, on: :create
  validates :via, inclusion: { in: VIAS }

  before_destroy { raise ActiveRecord::ReadOnlyRecord, "signatures is append-only (KIO-05)" }

  scope :valid_at, ->(time) { where("expires_at > ?", time) }

  def readonly?
    persisted?
  end

  def valid_now?
    expires_at.future?
  end

  # La signature correspond-elle encore au texte et à l'image enregistrés ?
  def intact?
    policy.content_sha256(locale) == policy_sha256 && (!image.attached? || Digest::SHA256.hexdigest(image.download) == image_sha256)
  end
end
