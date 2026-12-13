# frozen_string_literal: true

module Seuil
  module Installer
    # Clés que bin/seuil-config accepte dans /config/seuil.env (liste FERMÉE, arbitrage Axionyx du 09/12 19:39Z) :
    # celles de .env.production.example hors secrets générés et comptes MySQL, et les réglages des connecteurs lus par
    # le code (garde : spec/bin/seuil_config_spec.rb, chaque clé est lue par app/, config/ ou lib/).
    module ConfigKeys
      # Gérées par l'installation : jamais modifiées par bin/seuil-config (données chiffrées, comptes MySQL).
      MANAGED = %w[
        SECRET_KEY_BASE ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY
        ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT SEUIL_FILE_ENCRYPTION_KEY SEUIL_OPS_TOKEN RAILS_ENV DB_HOST DB_PORT
        SEUIL_DATABASE_USER SEUIL_DATABASE_PASSWORD SEUIL_DATABASE_ADMIN_USER SEUIL_DATABASE_NAME
      ].freeze
      # Compte de migration et root MySQL : volume seuil_migration seulement (ADR-0006).
      MIGRATION = %w[SEUIL_DATABASE_ADMIN_PASSWORD MYSQL_ROOT_PASSWORD].freeze

      KNOWN = %w[
        SEUIL_HOST SEUIL_APP_URL SEUIL_ASSUME_SSL SEUIL_FORCE_SSL DB_SSL_MODE DB_SSL_CA RAILS_MAX_THREADS RAILS_LOG_LEVEL JOB_CONCURRENCY
        WEB_CONCURRENCY SEUIL_STORAGE_SERVICE SEUIL_S3_ACCESS_KEY_ID SEUIL_S3_SECRET_ACCESS_KEY SEUIL_S3_BUCKET
        SEUIL_S3_ENDPOINT SEUIL_S3_REGION SEUIL_S3_FORCE_PATH_STYLE
        SEUIL_DIRECTORY_ADAPTER LDAP_HOST LDAP_PORT LDAP_TLS LDAP_TLS_VERIFY LDAP_CA_FILE LDAP_BASE_DN LDAP_BIND_DN
        LDAP_BIND_PASSWORD LDAP_USER_FILTER LDAP_FLAVOR LDAP_TIMEOUT SEUIL_SSO_ROLE_MAX_IDLE_DAYS SEUIL_SSO_DOMAIN_GRACE_DAYS
        SEUIL_ACCESS_CONTROL_ADAPTER EXOS_BASE_URL EXOS_API_KEY EXOS_USERNAME EXOS_PASSWORD EXOS_TENANT_ID
        EXOS_PERSON_TYPE EXOS_CHECK_PROFILE EXOS_TIMEOUT
        SEUIL_WIFI_ADAPTER UNIFI_BASE_URL UNIFI_API_KEY UNIFI_SITE_ID UNIFI_GUEST_SSID UNIFI_TIMEOUT
        SEUIL_PRINTING_ADAPTER
        SEUIL_MESSAGING_ADAPTER SEUIL_MESSAGING_FALLBACK SMTP_HOST SMTP_PORT SMTP_USER SMTP_PASSWORD SMTP_STARTTLS
        SEUIL_MAIL_FROM M365_TENANT_ID M365_CLIENT_ID M365_CLIENT_SECRET M365_MAILBOX M365_TIMEOUT
        SEUIL_SMS_ADAPTER SMS_GATEWAY_BASE_URL SMS_GATEWAY_ACCOUNT SMS_GATEWAY_TOKEN SMS_GATEWAY_SENDER
        SMS_GATEWAY_DEFAULT_COUNTRY_CODE SMS_GATEWAY_TIMEOUT SMS_ALLOWED_COUNTRY_CODES SMS_PLATFORM_DAILY_MAX
        SEUIL_INTRANET_ADAPTER SEUIL_INTRANET_WEBHOOK_URL SEUIL_INTRANET_WEBHOOK_SECRET SEUIL_INTRANET_WEBHOOK_ALLOWED_HOSTS
        SEUIL_TEAMS_ADAPTER TEAMS_WORKFLOW_URL TEAMS_TIMEOUT
        SEUIL_MAILBOX_ADAPTER SEUIL_INVITATIONS_ADDRESS SEUIL_INVITATIONS_AUTHSERV_ID SEUIL_INVITATIONS_IMAP_HOST
        SEUIL_INVITATIONS_IMAP_PORT SEUIL_INVITATIONS_IMAP_USER SEUIL_INVITATIONS_IMAP_PASSWORD
        SEUIL_INVITATIONS_IMAP_FOLDER SEUIL_INVITATIONS_IMAP_ARCHIVE
        SEUIL_WEBHOOKS_ALLOWED_HOSTS SEUIL_BACKUP_AGE_RECIPIENT SEUIL_BACKUP_SIGNING_KEY SEUIL_PLATFORM_ADMINS
      ].freeze
      # Secrets : valeur seulement par l'entrée standard (saisie masquée sur un terminal), jamais en argument
      # (historique du shell, ps ; revue de code i-m11). Par le nom (PASSWORD, SECRET, TOKEN, API_KEY), plus une décision
      # EXPLICITE pour toute clé qui désigne une adresse (URL, ADDRESS, DSN ; i-m12, Axionyx 19:53Z) : rangée dans
      # SECRET_ADDRESSES ou NOT_SECRET, sinon spec/bin/seuil_config_spec.rb échoue.
      SECRET_ADDRESSES = %w[
        TEAMS_WORKFLOW_URL SEUIL_INTRANET_WEBHOOK_URL
      ].freeze # signature dans l'adresse (Power Automate sig=, webhook signé)
      NOT_SECRET = %w[
        SEUIL_APP_URL EXOS_BASE_URL UNIFI_BASE_URL SMS_GATEWAY_BASE_URL SEUIL_INVITATIONS_ADDRESS
      ].freeze # adresses publiques ou de service, sans élément secret
      SECRET = (KNOWN.grep(/PASSWORD|SECRET|TOKEN|API_KEY/) + SECRET_ADDRESSES).uniq.freeze

      # Chiffrement vers une base externe (G5 FINAL M2, revue de code 10h43) : SOURCE UNIQUE des valeurs admises, pour l'assistant
      # (Forms), bin/seuil-config (refus à « set ») et le démarrage (config/database.yml). CA fourni : chemin FIXE dans les
      # conteneurs, monté par compose.community.yaml depuis SEUIL_DB_CA_FILE (.env à côté du compose).
      DB_SSL_MODES = %w[required verify_identity].freeze
      CA_FILE = "/run/seuil/db-ca.pem"
      # Clés dont la valeur est contrôlée avant écriture ; vide refusé (« utilisez unset ») : une valeur vidée par erreur
      # ne désactive jamais le chiffrement.
      VALUE_FORMATS = { "DB_SSL_MODE" => /\A(?:#{DB_SSL_MODES.join('|')})\z/, "DB_SSL_CA" => /\A#{Regexp.escape(CA_FILE)}\z/ }.freeze

      # Message d'erreur (sans la valeur) ou nil.
      def self.invalid_value(key, value)
        format = VALUE_FORMATS[key]
        return nil unless format
        return "valeur vide : pour retirer la clé, utilisez unset (#{key})" if value.to_s.empty?
        return nil if value.match?(format)

        key == "DB_SSL_MODE" ? "#{key} : #{DB_SSL_MODES.join(' ou ')}" : "#{key} : seulement #{CA_FILE} (SEUIL_DB_CA_FILE)"
      end
    end
  end
end
