# frozen_string_literal: true

# Adresses des administrateurs actifs (détenteurs de roles.manage) de l'entité COURANTE, pour les alertes de sécurité
# (arrêt de la synchronisation de l'annuaire, changement de la connexion unique). `except` écarte l'auteur du changement.
module TenantAdmins
  module_function

  def emails(tenant, except: nil)
    roles = Role.where(tenant_id: [ nil, tenant.id ]).select { |role| role.permissions.include?(Seuil::Permissions::ROLES_MANAGE) }.map(&:id)
    users = User.where(id: RoleAssignment.where(role_id: roles).select(:user_id), active: true).where.not(email: [ nil, "" ])
    users = users.where.not(id: except.id) if except.is_a?(User)
    users.pluck(:email).uniq - [ except.try(:email) ].compact
  end
end
