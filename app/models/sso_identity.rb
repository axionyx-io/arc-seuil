# frozen_string_literal: true

# Identité OIDC d'un utilisateur (INT-09) : (fournisseur, émetteur, sujet). Le sujet n'est stocké qu'en empreinte HMAC
# qui porte aussi l'émetteur : un changement d'émetteur ou de fournisseur ne retrouve jamais une ancienne identité (un
# nouveau fournisseur ne peut pas reprendre un compte existant en émettant le même `sub`).
class SsoIdentity < ApplicationRecord
  include TenantScoped
  include HasPublicId

  belongs_to :sso_provider
  belongs_to :user

  validates :subject_digest, presence: true, length: { is: 64 }, uniqueness: { scope: :sso_provider_id }
  validate { errors.add(:sso_provider, :invalid) if sso_provider && sso_provider.tenant_id != tenant_id }

  def self.digest(issuer, subject)
    OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key("seuil:sso:subject", 32), "#{issuer}\n#{subject}")
  end
end
