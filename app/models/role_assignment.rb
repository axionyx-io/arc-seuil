# frozen_string_literal: true

# Attribution d'un rôle à un utilisateur pour une entité, manuelle, déduite d'un groupe AD (INT-01) ou d'un groupe porté
# par la connexion unique OIDC/SAML de l'entité (INT-09, « sso_group », groupe « oidc:… » ou « saml:… »).
class RoleAssignment < ApplicationRecord
  include TenantScoped

  SOURCES = %w[manual ad_group sso_group].freeze
  # Attributions qui suivent un groupe (retirées avec la correspondance, jamais à la main).
  GROUP_SOURCES = %w[ad_group sso_group].freeze

  belongs_to :user
  belongs_to :role

  validates :source, inclusion: { in: SOURCES }
  validates :ad_group_dn, presence: true, if: -> { GROUP_SOURCES.include?(source) }
  validates :role_id, uniqueness: { scope: [ :tenant_id, :user_id ] }
  validate :role_belongs_to_tenant_or_built_in

  private

  def role_belongs_to_tenant_or_built_in
    return if role.nil? || role.built_in? || role.tenant_id == tenant_id

    errors.add(:role, :invalid)
  end
end
