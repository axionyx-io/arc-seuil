# frozen_string_literal: true

module App
  module Admin
    # Rôles de l'entité (ADM-09) : rôles intégrés (lecture seule) et personnalisés, attributions individuelles et par
    # groupe AD, catalogue des permissions ; administrateur (roles.manage) seulement. Garde-fous : RoleAdministration.
    class RolesController < BaseController
      rescue_from RoleAdministration::Refused do |error|
        render json: { error: "refused", reason: error.message }, status: :unprocessable_content
      end

      def index
        authorize RoleAssignment
        admin = RoleAdministration.new(pundit_user)
        roles = admin.roles.to_a
        assignments = RoleAssignment.includes(:user, :role).order(:user_id).to_a
        mappings = GroupRoleMapping.includes(:role).order(:group_dn).to_a
        @display_dns = mappings.to_h { |m| [ m.group_dn, m.display_dn ] }
        render json: {
          roles: roles.map { |role| role_json(role, assignments) },
          assignments: assignments.group_by(&:user).map { |user, list| assignment_json(user, list) }.sort_by { |a| a[:user][:name].to_s },
          group_mappings: mappings.map { |m| { public_id: m.public_id, group_dn: m.group_dn, group_dn_display: m.group_dn_display, role: m.role.key } },
          # Choix du DN parmi les groupes déjà connus de l'entité, saisie libre gardée (option b).
          known_groups: GroupRoleMapping.known_dns,
          permissions: Seuil::Permissions::ALL,
          grantable: pundit_user.permissions,
          me: current_user.public_id
        }
      end

      def create
        authorize RoleAssignment, :create?
        role = RoleAdministration.new(pundit_user).create_role!(**role_params.to_h.symbolize_keys.slice(:key, :name_i18n, :permissions))
        render json: { role: role_json(role, []) }, status: :created
      end

      def update
        authorize RoleAssignment, :create?
        admin = RoleAdministration.new(pundit_user)
        role = admin.update_role!(admin.find_role!(params[:id]), **role_params.to_h.symbolize_keys.slice(:name_i18n, :permissions))
        render json: { role: role_json(role, []) }
      end

      def destroy
        authorize RoleAssignment, :destroy?
        admin = RoleAdministration.new(pundit_user)
        admin.delete_role!(admin.find_role!(params[:id]))
        head :no_content
      end

      private

      def role_params
        params.expect(role: [ :key, { name_i18n: Tenant::SUPPORTED_LOCALES }, { permissions: [] } ])
      end

      def role_json(role, assignments)
        { key: role.key, name: role.name, name_i18n: role.name_i18n, built_in: role.built_in?, permissions: role.permissions,
          users_count: assignments.count { |a| a.role_id == role.id },
          approvers_unreachable: VisitApproval.unreachable_role?(role) } # VIS-16,
      end

      def assignment_json(user, list)
        { user: { public_id: user.public_id, login: user.login, name: user.name, active: user.active, locked: user.locked?,
                  two_factor_resettable: current_tenant.two_factor_required && user.ldap? && user.otp_enabled? },
          roles: list.map { |a| { key: a.role.key, source: a.source, group: a.ad_group_dn && (@display_dns[a.ad_group_dn] || a.ad_group_dn) } } }
      end
    end
  end
end
