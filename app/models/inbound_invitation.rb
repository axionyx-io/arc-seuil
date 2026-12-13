# frozen_string_literal: true

# Invitation de réunion reçue sur la boîte dédiée (INT-11, VIS-15), gardée comme proposition pour son organisateur, un
# hôte connu de l'entité : « request » (nouvelle réunion ou modification) ou « cancel » (annulation). Rien ne devient une
# visite, ne change ni n'est annulé sans la confirmation de l'hôte. Objet, lieu et participants (nom, adresse) chiffrés ;
# UID et Message-ID gardés en empreintes (rapprochement et doublons, sans donnée lisible).
class InboundInvitation < ApplicationRecord
  include TenantScoped
  include HasPublicId

  KINDS = %w[request cancel].freeze
  STATUSES = %w[pending confirmed applied dismissed superseded].freeze

  serialize :attendees, coder: JSON # [{ "name" => …, "email" => … }], avant le chiffrement
  encrypts :subject, :location, :attendees

  belongs_to :host_user, class_name: "User"
  belongs_to :visit, optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }

  scope :pending, -> { where(status: "pending") }

  def self.digest(value) = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, "inbound_invitation:#{value}")

  # Visite déjà créée pour la même réunion (UID), la plus récente.
  def linked_visit
    visit || self.class.where(ical_uid_digest: ical_uid_digest).where.not(visit_id: nil).order(:id).last&.visit
  end
end
