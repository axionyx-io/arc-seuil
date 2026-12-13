# frozen_string_literal: true

module CrossTenant
  # Lectures d'appartenance hors portée, nécessaires à la synchronisation des rôles depuis
  # l'annuaire : quelles entités font correspondre ces groupes, et quelles attributions « groupe AD »
  # un utilisateur détient, toutes entités confondues (ADR-0003).
  module Membership
    module_function

    def mappings_for_groups(group_dns)
      dns = Array(group_dns).map { |dn| dn.to_s.downcase }
      return [] if dns.empty?

      ActsAsTenant.without_tenant { GroupRoleMapping.includes(:tenant, :role).where(group_dn: dns).to_a }
    end

    def ad_group_assignments(user)
      ActsAsTenant.without_tenant { RoleAssignment.includes(:tenant).where(user_id: user.id, source: "ad_group").to_a }
    end
  end
end
