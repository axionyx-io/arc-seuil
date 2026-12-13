# frozen_string_literal: true

module Authentication
  # Adresses de la connexion unique (INT-09) : retour OIDC, ACS et audience SAML. Elles viennent de l'adresse CONFIGURÉE de
  # l'application (SEUIL_APP_URL, sinon https://SEUIL_HOST), jamais de l'en-tête Host d'une requête (G5 INT-09, LOW-2) :
  # une audience ou une adresse de retour fabriquée par un en-tête serait sinon acceptée. En production sans adresse
  # configurée, la connexion unique reste fermée ; le développement et les tests prennent l'adresse de la requête.
  module SsoUrls
    ROLE_MAX_IDLE_DAYS = 7..365
    ROLE_MAX_IDLE_DEFAULT = 30
    # Délai avant qu'un domaine dont la preuve DNS échoue redevienne « à prouver » (revue sécurité 0ddf6fc LOW-7) : jamais
    # 0 (un seul échec DNS d'une nuit ferait reprouver le domaine) ni une valeur absurde (un domaine expiré puis racheté
    # garderait sa preuve) ; hors 1..60 ou illisible → 7, et `valid` faux (avertissement).
    DOMAIN_GRACE_DAYS = 1..60
    DOMAIN_GRACE_DEFAULT = 7

    module_function

    # Jours sans connexion avant le retrait des rôles SSO (G5 INT-09 LOW-6) : jamais 0 ni une valeur absurde, qui
    # videraient toutes les entités en une nuit ; hors 7..365 ou illisible → 30, et `valid` faux (avertissement).
    def role_max_idle_days(raw = Seuil.config.dig(:sso, :role_max_idle_days))
      bounded_days(raw, ROLE_MAX_IDLE_DAYS, ROLE_MAX_IDLE_DEFAULT)
    end

    def domain_grace_days(raw = Seuil.config.dig(:sso, :domain_recheck_grace_days))
      bounded_days(raw, DOMAIN_GRACE_DAYS, DOMAIN_GRACE_DEFAULT)
    end

    # [jours, valide] : un entier dans les bornes, sinon la valeur par défaut et faux.
    def bounded_days(raw, range, default)
      days = Integer(raw.to_s.strip, 10)
      range.cover?(days) ? [ days, true ] : [ default, false ]
    rescue ArgumentError, TypeError
      [ default, false ]
    end

    # Avertissement de démarrage (config/initializers/sso.rb) ; vrai si une valeur réglée est rejetée.
    def warn_if_invalid!(logger = Rails.logger)
      checks = [ [ "SEUIL_SSO_ROLE_MAX_IDLE_DAYS", role_max_idle_days, ROLE_MAX_IDLE_DAYS ],
                 [ "SEUIL_SSO_DOMAIN_GRACE_DAYS", domain_grace_days, DOMAIN_GRACE_DAYS ] ]
      invalid = checks.reject { |_, (_, valid), _| valid }
      invalid.each do |setting, (days, _), range|
        logger.warn({ event: "sso.config_invalid", setting: setting, used_days: days, allowed: "#{range.min}..#{range.max}" }.to_json)
      end
      invalid.any?
    end

    def base(request)
      configured = Seuil.config.dig(:sso, :app_url).to_s.delete_suffix("/")
      return configured if configured.present?

      Rails.env.production? ? nil : request.base_url
    end

    def oidc_redirect_uri(base) = "#{base}/app/sso/callback"

    def saml_acs_url(base) = "#{base}/app/sso/saml/acs"

    def saml_entity_base(base) = "#{base}/app/sso/saml"
  end
end
