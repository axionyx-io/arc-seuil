# frozen_string_literal: true

# Sujet des politiques Pundit : un utilisateur, une entité et l'ensemble des permissions qu'il y détient
# (union des rôles attribués). Construit par App::BaseController à chaque requête.
class AuthContext
  attr_reader :user, :tenant, :permissions

  def initialize(user, tenant)
    @user = user
    @tenant = tenant
    @permissions = tenant ? self.class.separate(CrossTenant::Authentication.roles_for(user, tenant).flat_map(&:permissions).uniq).freeze : [].freeze
  end

  # Séparation des rôles (ADR-0024, G5 PC1) : qui gère les rôles ne lit jamais les carnets d'adresses de tous, même si
  # un autre administrateur (ou un groupe AD) lui a donné le rôle Réception.
  def self.separate(permissions)
    return permissions unless permissions.include?(Seuil::Permissions::ROLES_MANAGE)

    permissions - [ Seuil::Permissions::VISITORS_READ_ALL ]
  end

  # Hôtes qui ont délégué à cet utilisateur dans l'entité courante (NOT-05) : il voit et prépare leurs visites comme les
  # siennes, avec ses propres permissions « own », jamais plus.
  def delegator_ids
    @delegator_ids ||= tenant ? ActsAsTenant.with_tenant(tenant) { NotificationPreference.delegator_ids(user) } : []
  end

  def can?(permission)
    permissions.include?(permission.to_s)
  end

  def any?(*perms)
    perms.any? { |p| can?(p) }
  end
end
