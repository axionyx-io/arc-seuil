# frozen_string_literal: true

# Avis au titulaire d'un compte de l'annuaire : la double authentification de son compte vient d'être enrôlée
# (relecture de sécurité du 27/11, MEDIUM M1). S'il n'en est pas l'auteur, il prévient un administrateur, qui lève
# l'enrôlement. Un seul e-mail, dans la première entité du compte (ligne `notifications` scopée) ; un envoi qui échoue
# n'empêche jamais la connexion.
module TwoFactorEnrolledNotice
  module_function

  def deliver(user)
    return if user.email.blank?

    tenant = CrossTenant::Authentication.tenants_for(user).first or return
    ActsAsTenant.with_tenant(tenant) do
      Notifier.email(mailer: "AdminMailer", action: "two_factor_enrolled", to: user.email, locale: tenant.default_locale, visit: nil,
                     params: { tenant: tenant, login: user.login, at: Time.current.iso8601 })
    end
  rescue StandardError => e
    Rails.logger.warn("TwoFactorEnrolledNotice : avis non mis en file (#{e.class})")
  end
end
