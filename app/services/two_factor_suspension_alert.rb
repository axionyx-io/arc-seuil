# frozen_string_literal: true

# Alerte aux AUTRES administrateurs actifs de l'entité (ADR-0029) : un compte de l'annuaire vient d'être suspendu
# temporairement après 10 codes de double authentification faux. Contenu minimal (NOT-04) : identifiant, heure, durée ;
# ni adresse IP, ni code essayé. Le compte suspendu ne reçoit pas l'alerte.
module TwoFactorSuspensionAlert
  module_function

  def deliver(user, tenant)
    at = Time.current.iso8601
    minutes = User::DIRECTORY_SUSPENSION.in_minutes.to_i
    TenantAdmins.emails(tenant, except: user).each do |email|
      Notifier.email(mailer: "AdminMailer", action: "two_factor_suspended", to: email, locale: tenant.default_locale, visit: nil,
                     params: { tenant: tenant, login: user.login, at: at, minutes: minutes }, actor: user)
    end
  end
end
