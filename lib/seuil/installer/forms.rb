# frozen_string_literal: true

require "uri"
require_relative "../hosts"
require_relative "config_keys" # CA_FILE : source unique avec bin/seuil-config (revue de code 10h43)
require_relative "config_store" # ConfigStore::UNLINKED_ADAPTERS (settings) : chargé ici, jamais supposé
require_relative "../production_secrets" # règle des mots de passe de la base : SOURCE UNIQUE avec le démarrage

module Seuil
  module Installer
    # Validation des écrans 2 à 5. Chaque méthode rend [valeurs propres, erreurs { champ => clé de message }].
    module Forms
      SLUG = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
      LOGIN = /\A[a-z0-9][a-z0-9._-]{1,62}\z/
      BUNDLED_DB_NAME = /\Aseuil_[a-z0-9_]{1,40}\z/
      DB_NAME = /\A[A-Za-z0-9_]{1,48}\z/
      DB_USER = /\A[A-Za-z0-9_.-]{1,32}\z/
      NETWORK_HOST = /\A[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?\z/
      EMAIL = /\A[^@\s<>"',;]{1,64}@[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?\z/
      CONTROL = /[\u0000-\u001f\u007f]/
      # Base externe : chiffrement (G5 FINAL M2). required = TLS exigé (défaut) ; verify = certificat vérifié
      # (verify_identity) par le fichier fourni (/run/seuil/db-ca.pem), sinon les certificats du système ; disabled = en clair.
      TLS_MODES = %w[required verify disabled].freeze
      SYSTEM_CA = "/etc/ssl/certs/ca-certificates.crt"

      # Fichier CA monté (Axionyx 11h44-11h45, revue de code 10h45) : :none = rien de fourni (/dev/null par défaut, périphérique ;
      # absent ; fichier vide) → certificats du système ; :file = fichier ORDINAIRE, non vide, lisible ; :unreadable =
      # tout le reste : fichier illisible (droits), RÉPERTOIRE (chemin hôte inexistant : Docker en crée un), lien cassé ;
      # jamais un repli silencieux sur le système. Lu SEULEMENT si « Vérifier » est choisi.
      def self.ca_file = ConfigKeys::CA_FILE

      def self.provided_ca(path = ca_file)
        return :unreadable if File.symlink?(path) && !File.exist?(path)
        return :none if !File.exist?(path) || File.chardev?(path)
        return :unreadable unless File.file?(path) && File.readable?(path)

        File.size(path).zero? ? :none : :file
      end

      module_function

      def text(value, max: 120) = value.to_s.strip[0, max + 1].to_s

      def port(value)
        number = value.to_s.strip
        number.match?(/\A\d{1,5}\z/) && number.to_i.between?(1, 65_535) ? number.to_i.to_s : nil
      end

      def secret_ok?(value) = !value.to_s.empty? && value.to_s.length <= 200 && !value.to_s.match?(CONTROL)
      # Mots de passe des comptes MySQL : MySQL 8.4.11 (caching_sha2_password) refuse plus de 256 OCTETS (mesuré le 10/12 :
      # 257 → ERROR 1396) ; l'écran refuse ce que MySQL refuse. Même règle dans docker/mysql/init.sh et
      # bin/community-restore.
      DB_PASSWORD_MAX_BYTES = 256
      def db_secret_ok?(value) = secret_ok?(value) && value.to_s.bytesize <= DB_PASSWORD_MAX_BYTES

      # Écran 2. bundled : comptes générés (lus dans seuil.env) ; external : saisis.
      def database(params, generated)
        mode = params["mode"] == "external" ? "external" : "bundled"
        name = text(params["name"], max: 48)
        errors = {}
        if mode == "bundled"
          errors["name"] = "invalid_bundled_name" unless name.match?(BUNDLED_DB_NAME)
          values = { "mode" => mode, "name" => name, "host" => generated["DB_HOST"], "port" => generated["DB_PORT"],
                     "app_user" => generated["SEUIL_DATABASE_USER"], "app_password" => generated["SEUIL_DATABASE_PASSWORD"],
                     "admin_user" => generated["SEUIL_DATABASE_ADMIN_USER"],
                     "admin_password" => generated["SEUIL_DATABASE_ADMIN_PASSWORD"] }
          return [ values, errors ]
        end

        values = { "mode" => mode, "name" => name, "host" => text(params["host"], max: 253), "port" => port(params["port"]),
                   "app_user" => text(params["app_user"], max: 32), "app_password" => params["app_password"].to_s,
                   "admin_user" => text(params["admin_user"], max: 32), "admin_password" => params["admin_password"].to_s,
                   "tls" => TLS_MODES.include?(params["tls"]) ? params["tls"] : "required", "ssl_ca" => "" }
        if values["tls"] == "verify"
          case provided_ca
          when :file then values["ssl_ca"] = ConfigKeys::CA_FILE
          when :unreadable then errors["tls"] = "ca_unreadable"
          end
        end
        errors["name"] = "invalid_db_name" unless name.match?(DB_NAME)
        errors["host"] = "invalid_host" unless values["host"].match?(NETWORK_HOST)
        errors["port"] = "invalid_port" if values["port"].nil?
        errors["app_user"] = "invalid_user" unless values["app_user"].match?(DB_USER)
        errors["admin_user"] = "invalid_user" unless values["admin_user"].match?(DB_USER)
        errors["app_user"] = "same_accounts" if values["app_user"] == values["admin_user"] && !errors.key?("app_user")
        errors["app_password"] = "invalid_db_password" unless db_secret_ok?(values["app_password"])
        errors["admin_password"] = "invalid_db_password" unless db_secret_ok?(values["admin_password"])
        database_password_errors(values).each { |field, error| errors[field] ||= error }
        [ values, errors ]
      end

      # Base EXTERNE (essai d'installation en conteneurs du 10/12, Axionyx 12h31) : la production refuse au démarrage un mot de passe de la base
      # trop court, égal à la valeur de .env.example ou resté à un gabarit ; l'écran 2 applique la MÊME règle (appel de
      # Seuil::ProductionSecrets.problems, jamais une copie), sous le champ fautif, sans la valeur.
      DB_PASSWORD_FIELDS = { "SEUIL_DATABASE_PASSWORD" => "app_password", "SEUIL_DATABASE_ADMIN_PASSWORD" => "admin_password" }.freeze

      def database_password_errors(values)
        env = DB_PASSWORD_FIELDS.to_h { |name, field| [ name, values[field] ] }
        Seuil::ProductionSecrets.issues(env, db_task: true).each_with_object({}) do |(name, kind), out|
          field = DB_PASSWORD_FIELDS[name] # les autres secrets obligatoires, absents de cet env réduit, ne comptent pas
          out[field] ||= kind == :too_short ? "db_password_short" : "db_password_example" if field
        end
      end

      # Écran 3 : adresse publique → SEUIL_HOST (nom d'hôte nu), SEUIL_APP_URL, TLS.
      def address(params)
        raw = text(params["url"], max: 300)
        uri = begin
          URI.parse(raw)
        rescue URI::InvalidURIError
          nil
        end
        valid = uri.is_a?(URI::HTTP) && uri.host && uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil? &&
                [ "", "/" ].include?(uri.path.to_s) && uri.host.downcase.match?(Seuil::Hosts::FORMAT)
        return [ { "url" => raw }, { "url" => "invalid_url" } ] unless valid

        https = uri.scheme == "https"
        host = uri.host.downcase
        port = uri.port == uri.default_port ? "" : ":#{uri.port}"
        [ { "url" => "#{uri.scheme}://#{host}#{port}", "host" => host, "https" => https }, {} ]
      end

      # Écran 4 : première entité et administrateur de secours.
      def tenant(params)
        values = { "tenant_name" => text(params["tenant_name"]), "slug" => text(params["slug"], max: 40).downcase,
                   "login" => text(params["login"], max: 63).downcase, "admin_name" => text(params["admin_name"]) }
        errors = {}
        errors["tenant_name"] = "required" if values["tenant_name"].empty? || values["tenant_name"].length > 120 || values["tenant_name"].match?(CONTROL)
        errors["slug"] = "invalid_slug" unless values["slug"].match?(SLUG)
        errors["login"] = "invalid_login" unless values["login"].match?(LOGIN)
        errors["admin_name"] = "required" if values["admin_name"].empty? || values["admin_name"].length > 120 || values["admin_name"].match?(CONTROL)
        [ values, errors ]
      end

      # Écran 5 : messagerie SMTP, ou « passer » (non reliée).
      def mail(params)
        return [ { "skip" => true }, {} ] if params["skip"] == "1"

        values = { "skip" => false, "host" => text(params["host"], max: 253), "port" => port(params["port"]),
                   "user" => text(params["user"], max: 200), "password" => params["password"].to_s,
                   "starttls" => params["starttls"] == "1", "from" => text(params["from"], max: 254) }
        errors = {}
        errors["host"] = "invalid_host" unless values["host"].match?(NETWORK_HOST)
        errors["port"] = "invalid_port" if values["port"].nil?
        errors["user"] = "invalid_text" if values["user"].match?(CONTROL)
        # Mot de passe du relais (externe) : longueur libre, comme Seuil::ProductionSecrets (SMTP_PASSWORD exempté).
        errors["password"] = "invalid_password" if !values["password"].empty? && !secret_ok?(values["password"])
        errors["from"] = "invalid_email" unless values["from"].match?(EMAIL)
        [ values, errors ]
      end

      # Réglages écrits dans seuil.env à l'étape 6.
      def settings(database:, address:, mail:)
        out = ConfigStore::UNLINKED_ADAPTERS.dup
        out["SEUIL_DATABASE_NAME"] = database["name"]
        if database["mode"] == "external"
          out.merge!("DB_HOST" => database["host"], "DB_PORT" => database["port"],
                     "SEUIL_DATABASE_USER" => database["app_user"], "SEUIL_DATABASE_PASSWORD" => database["app_password"],
                     "SEUIL_DATABASE_ADMIN_USER" => database["admin_user"],
                     "SEUIL_DATABASE_ADMIN_PASSWORD" => database["admin_password"])
          ssl = { "required" => "required", "verify" => "verify_identity" }[database["tls"]]
          out["DB_SSL_MODE"] = ssl if ssl
          out["DB_SSL_CA"] = database["ssl_ca"] if ssl == "verify_identity" && !database["ssl_ca"].to_s.empty?
        end
        out.merge!("SEUIL_HOST" => address["host"], "SEUIL_APP_URL" => address["url"],
                   "SEUIL_ASSUME_SSL" => address["https"].to_s, "SEUIL_FORCE_SSL" => address["https"].to_s)
        if mail["skip"]
          out["SEUIL_MESSAGING_ADAPTER"] = "none"
        else
          out.merge!("SEUIL_MESSAGING_ADAPTER" => "smtp", "SMTP_HOST" => mail["host"], "SMTP_PORT" => mail["port"],
                     "SMTP_USER" => mail["user"], "SMTP_PASSWORD" => mail["password"],
                     "SMTP_STARTTLS" => mail["starttls"].to_s, "SEUIL_MAIL_FROM" => mail["from"])
        end
        out
      end
    end
  end
end
