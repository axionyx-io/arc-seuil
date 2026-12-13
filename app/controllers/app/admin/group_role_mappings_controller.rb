# frozen_string_literal: true

module App
  module Admin
    # Groupe AD → rôle dans l'entité (ADM-09, INT-01) : effet à la prochaine connexion ou synchronisation du membre ;
    # le retrait retire tout de suite les attributions données par le groupe.
    class GroupRoleMappingsController < BaseController
      rescue_from RoleAdministration::Refused do |error|
        render json: { error: "refused", reason: error.message }, status: :unprocessable_content
      end

      def create
        authorize RoleAssignment, :create?
        admin = RoleAdministration.new(pundit_user)
        mapping = admin.map_group!(params.expect(:group_dn), admin.find_role!(params.expect(:role)))
        render json: { public_id: mapping.public_id, group_dn: mapping.group_dn, group_dn_display: mapping.group_dn_display, role: mapping.role.key }, status: :created
      end

      def destroy
        authorize RoleAssignment, :destroy?
        RoleAdministration.new(pundit_user).unmap_group!(GroupRoleMapping.find_by_public_id!(params[:id]))
        head :no_content
      end
    end
  end
end
