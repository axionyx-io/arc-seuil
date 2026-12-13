# frozen_string_literal: true

module Authentication
  # Verrouillage durable du compte local de secours (SECU-08, décision d'Axionyx du 16/11 19h06 ; User::LOCK_AFTER) :
  # au 10e échec consécutif, journal d'audit global (rescue_account.locked) et e-mail aux AUTRES administrateurs de
  # chaque entité où le compte a un rôle (RescueLockAlert). Une alerte qui échoue n'empêche jamais la réponse de refus.
  # Compte de l'annuaire sous double authentification (2FA tous comptes, ajout Axionyx 27/11 ; ADR-0029) : même seuil,
  # mais SUSPENSION TEMPORAIRE (User::DIRECTORY_SUSPENSION), jamais un verrou durable ; journal « two_factor.suspended »
  # et e-mail aux AUTRES administrateurs de chaque entité du compte (TwoFactorSuspensionAlert) à chaque suspension.
  module RescueLockout
    module_function

    def failed!(user, ip: nil)
      return unless user.register_failed_login!

      locked!(user, ip: ip)
    end

    # Alerte et journal d'une suspension ou d'un verrou que l'appelant vient de poser (register_failed_login! vrai), par
    # exemple sous son propre verrou de ligne (Login) : toujours HORS de ce verrou.
    def locked!(user, ip: nil)
      return directory_locked!(user, ip) unless user.local?

      Seuil::Audit.record("rescue_account.locked", actor: user.login, tenant: nil, subject: user, ip: ip,
                                                   after: { "failed_logins" => user.failed_logins })
      CrossTenant::Authentication.tenants_for(user).each do |tenant|
        ActsAsTenant.with_tenant(tenant) { RescueLockAlert.deliver(user, tenant) }
      rescue StandardError => e
        Rails.logger.warn("RescueLockout : alerte non mise en file (#{e.class})")
      end
    end

    def directory_locked!(user, ip)
      Seuil::Audit.record("two_factor.suspended", actor: user.login, tenant: nil, subject: user, ip: ip,
                                                  after: { "failed_logins" => user.failed_logins,
                                                           "minutes" => User::DIRECTORY_SUSPENSION.in_minutes.to_i })
      CrossTenant::Authentication.tenants_for(user).each do |tenant|
        ActsAsTenant.with_tenant(tenant) { TwoFactorSuspensionAlert.deliver(user, tenant) }
      rescue StandardError => e
        Rails.logger.warn("RescueLockout : alerte de suspension non mise en file (#{e.class})")
      end
    end
  end
end
