# frozen_string_literal: true

module Authentication
  # Issue d'une tentative de connexion, commune à l'annuaire, au compte de secours et à la connexion unique (INT-09) :
  # session ouverte et journalisée, ou échec journalisé dans la chaîne d'audit globale.
  module Outcomes
    private

    def open_session(user, source: user.source)
      session, token = Session.open!(user, ip: @ip, user_agent: @user_agent)
      user.update_column(:last_login_at, Time.current) # rubocop:disable Rails/SkipsModelValidations
      Seuil::Audit.record("session.login", actor: user, tenant: nil, subject: session, ip: @ip, user_agent: @user_agent,
                                           after: { "source" => source })
      Authentication::Result.success(user, session, token)
    end

    # `shown` : raison rendue à l'écran quand elle diffère de celle du journal (compte verrouillé : la réponse est celle
    # d'un mot de passe ou d'un code faux, pas d'énumération).
    def fail!(login, reason, shown: reason, user: nil)
      # Identifiant non saisi : « Inconnu » (comme le blocage par débit), jamais « Système » (garde du Journal, 28/11).
      Seuil::Audit.record("session.login_failed", actor: login.presence || "unknown", tenant: nil, ip: @ip, user_agent: @user_agent,
                                                  after: { "reason" => reason.to_s })
      Authentication::Result.failure(shown, user: user)
    end

    # Motifs d'échec écrits au journal (session.login_failed) : liste fermée, libellés FR/DE/EN du Journal
    # (Seuil::AuditCatalog, garde des valeurs brutes).
    FAILURE_REASONS = %w[invalid_credentials account_disabled account_locked directory_unavailable invalid_otp otp_not_enabled
                         sso_account_conflict sso_assertion_invalid sso_denied sso_domain_mismatch sso_expired sso_groups_overage
                         sso_no_role sso_rejected sso_state sso_subject sso_suspended sso_unavailable sso_unknown_domain].freeze
  end
end
