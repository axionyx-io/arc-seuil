# frozen_string_literal: true

# Gestion des rôles d'une entité (ADM-09), sous la portée de l'entité courante, pour un acteur qui détient roles.manage.
# Garde-fous :
# - pas d'élévation (G5 PC1, HIGH) : un rôle créé, modifié, attribué ou donné à un groupe AD ne contient que des
#   permissions que l'acteur détient lui-même, à la seule exception de visitors.read_all (ADR-0024 : l'administrateur
#   donne le rôle Réception sans lire les carnets) ; cette exception ne profite jamais à un gestionnaire des rôles, car
#   AuthContext retire visitors.read_all à tout compte qui détient roles.manage (séparation des rôles) ;
#   les 4 rôles intégrés ne se modifient pas ;
# - l'acteur ne s'attribue ni ne se retire aucun rôle (quatre yeux) ;
# - l'entité garde toujours au moins un compte actif qui détient roles.manage (sinon refus et retour arrière) ;
# - un retrait (attribution, correspondance de groupe, rôle modifié ou supprimé) ferme les connexions temps réel des
#   personnes touchées : leurs abonnements sont revérifiés tout de suite (la session HTTP l'est à chaque requête).
class RoleAdministration
  class Refused < StandardError; end

  def initialize(context)
    @context = context
    @tenant = context.tenant
  end

  # Rôles attribuables dans l'entité : intégrés et personnalisés de l'entité.
  def roles
    Role.where(tenant_id: [ nil, @tenant.id ]).order(Arel.sql("tenant_id IS NOT NULL"), :key)
  end

  def find_role!(key)
    roles.find_by!(key: key.to_s)
  end

  def create_role!(key:, name_i18n:, permissions:)
    permissions = checked_permissions!(permissions)
    role = Role.create!(tenant: @tenant, key: key, name_i18n: name_i18n, permissions: permissions)
    Seuil::Audit.record("role.created", subject: @tenant, after: { "role" => role.key, "permissions" => role.permissions })
    role
  end

  def update_role!(role, name_i18n: nil, permissions: nil)
    raise Refused, "built_in" if role.built_in?

    before = role.permissions
    guarded(affected: users_with(role)) do
      role.update!(name_i18n: name_i18n || role.name_i18n, permissions: permissions ? checked_permissions!(permissions) : role.permissions)
    end
    Seuil::Audit.record("role.updated", subject: @tenant, before: { "role" => role.key, "permissions" => before },
                                        after: { "role" => role.key, "permissions" => role.permissions })
    role
  end

  def delete_role!(role)
    raise Refused, "built_in" if role.built_in?

    guarded(affected: users_with(role)) do
      RoleAssignment.where(role: role).delete_all
      GroupRoleMapping.where(role: role).delete_all
      role.destroy!
    end
    Seuil::Audit.record("role.deleted", subject: @tenant, before: { "role" => role.key, "permissions" => role.permissions })
  end

  def assign!(user, role)
    raise Refused, "self" if user == @context.user

    grantable!(role.permissions)

    assignment = RoleAssignment.find_or_create_by!(user: user, role: role) { |a| a.source = "manual" }
    Seuil::Audit.record("role.granted", subject: user, after: { "role" => role.key, "source" => "manual" })
    assignment
  end

  # Retire une attribution manuelle ; une attribution venue d'un groupe AD se retire par sa correspondance.
  def revoke!(user, role)
    raise Refused, "self" if user == @context.user

    assignment = RoleAssignment.find_by!(user: user, role: role)
    raise Refused, "ad_group" if RoleAssignment::GROUP_SOURCES.include?(assignment.source)

    guarded(affected: [ user ]) { assignment.destroy! }
    Seuil::Audit.record("role.revoked", subject: user, before: { "role" => role.key, "source" => "manual" })
  end

  # Le rôle est donné aux membres du groupe à leur prochaine connexion ou à la synchronisation horaire (INT-01).
  def map_group!(group_dn, role)
    grantable!(role.permissions)
    mapping = GroupRoleMapping.create!(group_dn: group_dn, role: role)
    Seuil::Audit.record("group_mapping.created", subject: @tenant, after: { "role" => role.key, "group" => mapping.display_dn })
    mapping
  end

  # Retirer la correspondance retire tout de suite les attributions qu'elle avait données.
  def unmap_group!(mapping)
    assignments = RoleAssignment.where(role_id: mapping.role_id, source: RoleAssignment::GROUP_SOURCES, ad_group_dn: mapping.group_dn)
    guarded(affected: User.where(id: assignments.select(:user_id)).to_a) do
      assignments.delete_all
      mapping.destroy!
    end
    Seuil::Audit.record("group_mapping.deleted", subject: @tenant, before: { "role" => mapping.role.key, "group" => mapping.display_dn })
  end

  private

  # Permissions que l'acteur peut accorder : les siennes, plus visitors.read_all (voir l'en-tête).
  GRANTABLE_EXCEPTION = [ Seuil::Permissions::VISITORS_READ_ALL ].freeze

  def checked_permissions!(permissions)
    list = Array(permissions).map(&:to_s).uniq
    raise Refused, "unknown_permission" if (list - Seuil::Permissions::ALL).any?
    raise Refused, "empty" if list.empty?

    grantable!(list)
    list
  end

  def grantable!(permissions)
    raise Refused, "elevation" if (Array(permissions) - @context.permissions - GRANTABLE_EXCEPTION).any?
  end

  def users_with(role)
    User.where(id: RoleAssignment.where(role: role).select(:user_id)).to_a
  end

  def guarded(affected:)
    ActiveRecord::Base.transaction do
      # Deux retraits simultanés ne voient jamais chacun « un autre administrateur » (G5 PC1, LOW) : sérialisés par entité.
      Tenant.lock.find(@tenant.id)
      yield
      raise Refused, "last_admin" unless admin_remains?
    end
    affected.each { |user| Session.alive.where(user: user, tenant: @tenant).find_each(&:disconnect_cable!) }
  end

  def admin_remains?
    managing = Role.where(tenant_id: [ nil, @tenant.id ]).select { |role| role.permission?(Seuil::Permissions::ROLES_MANAGE) }.map(&:id)
    RoleAssignment.joins(:user).where(role_id: managing, users: { active: true }).exists?
  end
end
