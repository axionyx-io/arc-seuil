# frozen_string_literal: true

module App
  module Admin
    # Déblocage d'un compte local de secours verrouillé (SECU-08, User::LOCK_AFTER) par un administrateur (roles.manage)
    # d'une entité où ce compte a un rôle ; jamais par le compte lui-même (quatre yeux). Compte inconnu, sans rôle dans
    # l'entité, de la connexion unique ou non verrouillé : même 404 neutre. Journal d'audit de l'entité : qui, quand. Compte de
    # l'annuaire verrouillé par des échecs du second facteur (2FA tous comptes, ajout Axionyx 27/11) : même déblocage,
    # journalisé « two_factor.unlocked ».
    class RescueUnlocksController < BaseController
      def create
        authorize RoleAssignment, :create?
        user = User.where(id: RoleAssignment.select(:user_id), source: %w[local ldap]).where.not(locked_at: nil).find_by(public_id: params[:user_id].to_s)
        raise ActiveRecord::RecordNotFound if user.nil? || user == current_user
        # Compte de l'annuaire (suspendu par la règle 2FA d'une entité) : seuls les administrateurs d'une entité qui EXIGE
        # elle-même la double authentification lèvent la suspension (consigne d'Axionyx du 27/11 15h3x, isolation).
        raise ActiveRecord::RecordNotFound if user.ldap? && !current_tenant.two_factor_required

        user.unlock!
        Seuil::Audit.record(user.local? ? "rescue_account.unlocked" : "two_factor.unlocked", subject: user, after: { "by" => "admin" })
        render json: { unlocked: true }
      end
    end
  end
end
