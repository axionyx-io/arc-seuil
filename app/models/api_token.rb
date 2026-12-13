# frozen_string_literal: true

# Jeton de l'API publique, propre à une entité (INT-08, ADR-0020). Empreinte seule en base ; désigné dans les URL et
# les réponses par son identifiant public, jamais par son id (règle 3).
class ApiToken < ApplicationRecord
  include TenantScoped
  include HasPublicId
  include TokenDigestable

  SCOPES = %w[read write].freeze

  belongs_to :created_by, class_name: "User", optional: true

  validates :name, presence: true, uniqueness: { scope: :tenant_id }, length: { maximum: 120 }
  validate :scopes_known

  scope :usable, -> { where(revoked_at: nil).where("expires_at IS NULL OR expires_at > ?", Time.current) }

  # Retourne [api_token, jeton en clair] ; le clair n'est montré qu'une fois.
  def self.issue!(tenant:, name:, scopes: %w[read], expires_at: nil, created_by: nil)
    token = "seuil_#{generate_token}"
    record = create!(tenant: tenant, name: name, scopes: scopes, expires_at: expires_at, created_by: created_by,
                     token_digest: digest_token(token))
    [ record, token ]
  end

  def usable?
    revoked_at.nil? && (expires_at.nil? || expires_at.future?)
  end

  def scope?(scope)
    scopes.include?(scope.to_s)
  end

  def revoke!
    update!(revoked_at: Time.current)
  end

  def touch_used!
    update_column(:last_used_at, Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  private

  def scopes_known
    errors.add(:scopes, :invalid) unless scopes.is_a?(Array) && scopes.any? && (scopes - SCOPES).empty?
  end
end
