# frozen_string_literal: true

# Alerte aux AUTRES administrateurs actifs de l'entité (SECU-08) : un compte local de secours vient d'être verrouillé
# après 10 échecs consécutifs. Contenu minimal (NOT-04) : identifiant du compte, heure, marche à suivre ; ni adresse IP,
# ni mot de passe essayé. Le compte verrouillé ne reçoit pas l'alerte ; seul administrateur : personne n'est prévenu par
# e-mail, la console (seuil:unlock, docs/installation.md) reste le recours.
module RescueLockAlert
  module_function

  def deliver(user, tenant)
    at = Time.current.iso8601
    TenantAdmins.emails(tenant, except: user).each do |email|
      Notifier.email(mailer: "AdminMailer", action: "rescue_locked", to: email, locale: tenant.default_locale, visit: nil,
                     params: { tenant: tenant, login: user.login, at: at })
    end
  end
end
