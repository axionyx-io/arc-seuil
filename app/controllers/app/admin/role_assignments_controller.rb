# frozen_string_literal: true

module App
  module Admin
    # Attribution individuelle d'un rôle à un compte de l'annuaire (ADM-09) ; jamais à soi-même ; une attribution venue
    # d'un groupe AD se retire par sa correspondance. Les comptes de l'annuaire sont communs à toutes les entités (table
    # users non scopée) : un compte inconnu ou désactivé reçoit le même 404 neutre (pas d'énumération par la réponse).
    class RoleAssignmentsController < BaseController
      rescue_from RoleAdministration::Refused do |error|
        render json: { error: "refused", reason: error.message }, status: :unprocessable_content
      end

      def create
        authorize RoleAssignment, :create?
        admin = RoleAdministration.new(pundit_user)
        role = admin.find_role!(params.expect(:role))
        user = User.find_by!(login: params.expect(:login).to_s.strip.downcase, active: true)
        admin.assign!(user, role)
        render json: { assigned: true }, status: :created
      end

      def destroy
        authorize RoleAssignment, :destroy?
        admin = RoleAdministration.new(pundit_user)
        # Retrait : seuls les comptes qui ont un rôle dans l'entité courante (attributions scopées) sont trouvés.
        user = User.where(id: RoleAssignment.select(:user_id)).find_by!(public_id: params[:user_id].to_s)
        admin.revoke!(user, admin.find_role!(params[:id]))
        head :no_content
      end
    end
  end
end
