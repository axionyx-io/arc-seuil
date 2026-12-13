# frozen_string_literal: true

module App
  module Admin
    # Remise à zéro de la double authentification d'un compte de l'annuaire (consigne d'Axionyx du 27/11 15h3x,
    # relecture de sécurité M1 : téléphone perdu, ou enrôlé par quelqu'un d'autre que son titulaire, prévenu par e-mail)
    # par un administrateur (roles.manage) d'une entité où ce compte a un rôle ET qui exige elle-même la double
    # authentification ; jamais son propre compte. Secret, codes de secours et suspension effacés, sessions du compte
    # fermées : enrôlement imposé à la prochaine connexion. Compte inconnu, local, de la connexion unique, sans rôle dans
    # l'entité ou non enrôlé : même 404 neutre. Journal de l'entité : two_factor.reset.
    class TwoFactorResetsController < BaseController
      def create
        authorize RoleAssignment, :create?
        raise ActiveRecord::RecordNotFound unless current_tenant.two_factor_required

        user = User.where(id: RoleAssignment.select(:user_id), source: "ldap").find_by(public_id: params[:user_id].to_s)
        raise ActiveRecord::RecordNotFound if user.nil? || user == current_user || !user.otp_enabled?

        user.with_lock do
          user.update!(otp_secret: nil, otp_backup_codes: nil, otp_enabled_at: nil, otp_last_used_at: nil)
          user.unlock!
        end
        closed = user.sessions.delete_all
        Seuil::Audit.record("two_factor.reset", subject: user, after: { "by" => "admin", "sessions" => closed })
        render json: { reset: true }
      end
    end
  end
end
