# frozen_string_literal: true

require "securerandom"
require "fileutils"
require_relative "../env_file"

module Seuil
  module Installer
    # Configuration de l'installation par l'assistant, en DEUX volumes (ADR-0006 : l'application ne tient que le DML ;
    # arbitrage Axionyx du 09/12 19:25Z) :
    #   /config (seuil_config)       seuil.env : secrets de l'application, compte applicatif, réglages ; installed :
    #                                marqueur de fin ; install.lock : une installation à la fois. Monté par web et jobs.
    #   /migration (seuil_migration) migration.env : mot de passe du compte de migration (DDL) et de root MySQL. Monté
    #                                seulement par config, mysql, installer et migrate ; JAMAIS par web ni jobs.
    class ConfigStore
      APP_SECRETS = %w[
        SECRET_KEY_BASE ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY
        ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT SEUIL_FILE_ENCRYPTION_KEY SEUIL_OPS_TOKEN SEUIL_DATABASE_PASSWORD
      ].freeze
      # Variables qui ne vont QUE dans migration.env.
      MIGRATION_KEYS = %w[MYSQL_ROOT_PASSWORD SEUIL_DATABASE_ADMIN_PASSWORD].freeze
      GENERATED_SECRETS = (APP_SECRETS + MIGRATION_KEYS).freeze

      DEFAULTS = {
        "RAILS_ENV" => "production",
        "SEUIL_DATABASE_USER" => "seuil",
        "SEUIL_DATABASE_ADMIN_USER" => "seuil_admin",
        "DB_HOST" => "mysql",
        "DB_PORT" => "3306",
        "SEUIL_DATABASE_NAME" => "seuil_production"
      }.freeze

      # Adaptateurs non reliés de .env.production.example : jamais « fake » en production.
      UNLINKED_ADAPTERS = {
        "SEUIL_DIRECTORY_ADAPTER" => "none", "SEUIL_ACCESS_CONTROL_ADAPTER" => "none",
        "SEUIL_WIFI_ADAPTER" => "daily_passphrase", "SEUIL_PRINTING_ADAPTER" => "browser",
        "SEUIL_SMS_ADAPTER" => "none", "SEUIL_INTRANET_ADAPTER" => "none", "SEUIL_TEAMS_ADAPTER" => "none",
        "SEUIL_MAILBOX_ADAPTER" => "none", "SEUIL_STORAGE_SERVICE" => "local"
      }.freeze

      HEADER = "Arc Seuil : configuration et secrets de l'application (0600). Sauvegardez ce volume : sans lui, " \
               "les données chiffrées sont illisibles."
      MIGRATION_HEADER = "Arc Seuil : comptes de migration et root MySQL (0600). Jamais monté dans web ni jobs (ADR-0006)."

      # Page des codes de l'administrateur (secrets en mémoire seulement) : 15 min au plus après l'installation.
      DONE_TTL = 15 * 60

      attr_reader :dir, :migration_dir

      def initialize(dir, migration_dir: File.join(dir.to_s, "migration"))
        @dir = dir.to_s
        @migration_dir = migration_dir.to_s
      end

      def env_path = File.join(dir, "seuil.env")
      def migration_path = File.join(migration_dir, "migration.env")
      def marker_path = File.join(dir, "installed")
      def migrated_path = File.join(dir, "migrated")
      def codes_shown_path = File.join(dir, "codes-shown")
      # Codes perdus sans avoir été montrés (assistant redémarré après l'installation, secrets en mémoire seulement) :
      # écrit par server.rb, lu par handed_over? SEULEMENT. Hors archive, comme codes-shown : community-backup ne garde que
      # seuil.env, installed et migration.env (Axionyx 10/12 10h31, revue de code 09h32).
      def codes_lost_path = File.join(dir, "codes-lost")
      def lock_path = File.join(dir, "install.lock")

      def installed? = File.exist?(marker_path)
      def configured? = File.exist?(env_path) && File.exist?(migration_path)

      # Les deux fichiers réunis : seulement pour l'assistant (processus installer, qui monte les deux volumes).
      def values = app_values.merge(migration_values)
      def app_values = File.exist?(env_path) ? EnvFile.read(env_path) : {}
      def migration_values = File.exist?(migration_path) ? EnvFile.read(migration_path) : {}

      # Service `config` : crée les fichiers absents, n'en réécrit jamais un. Rend :created ou :kept.
      def generate!
        return :kept if configured?

        FileUtils.mkdir_p([ dir, migration_dir ], mode: 0o700)
        secrets = GENERATED_SECRETS.to_h { |key| [ key, self.class.secret ] }
        EnvFile.write(env_path, DEFAULTS.merge(secrets.except(*MIGRATION_KEYS)), header: HEADER) unless File.exist?(env_path)
        EnvFile.write(migration_path, secrets.slice(*MIGRATION_KEYS), header: MIGRATION_HEADER) unless File.exist?(migration_path)
        :created
      end

      # Réglages de l'assistant : les secrets générés ne sont jamais remplacés, sauf les identifiants d'un serveur MySQL
      # existant (choisis par l'exploitant) ; le mot de passe de migration va dans migration.env, jamais dans seuil.env.
      def merge!(settings)
        raise EnvFile::Invalid, "configuration absente : le service config n'a pas tourné" unless configured?

        settings = settings.transform_keys(&:to_s)
        EnvFile.write(env_path, app_values.merge(settings.except(*MIGRATION_KEYS)), header: HEADER)
        EnvFile.write(migration_path, migration_values.merge(settings.slice(*MIGRATION_KEYS)), header: MIGRATION_HEADER)
      end

      LANGS = %w[fr de en].freeze

      # lang : langue choisie dans l'assistant, écrite après l'heure pour la page d'attente de la porte (Axionyx 10/12
      # 07h31) ; toute autre valeur est omise.
      def mark_installed!(at: Time.now.utc, lang: nil)
        tmp = "#{marker_path}.tmp-#{Process.pid}"
        line = [ at.strftime("%Y-%m-%dT%H:%M:%SZ"), (lang if LANGS.include?(lang)) ].compact.join(" ")
        File.write(tmp, "#{line}\n", perm: 0o600)
        File.rename(tmp, marker_path)
      end

      # Page des codes rendue une fois en entier : l'heure seule, 0600, écriture atomique.
      def mark_codes_shown!(at: Time.now.utc) = write_stamp(codes_shown_path, at)

      # Assistant redémarré pendant que les codes attendaient (server.rb) : l'heure seule, 0600, écriture atomique.
      def mark_codes_lost!(at: Time.now.utc) = write_stamp(codes_lost_path, at)

      # L'assistant a fini son office : codes affichés, codes perdus au redémarrage de l'assistant (codes-lost), ou
      # installation plus vieille que DONE_TTL (codes perdus de toute façon ; une restauration ou une mise à jour garde
      # l'heure d'origine de installed, donc n'attend pas).
      def handed_over?(now: Time.now)
        return false unless installed?

        File.exist?(codes_shown_path) || File.exist?(codes_lost_path) || now - File.mtime(marker_path) > DONE_TTL
      rescue SystemCallError
        false
      end

      # Une seule source pour la porte de web (gate.rb) et la sortie de l'assistant (server.rb) : Rails ne prend le port
      # qu'une fois le schéma de CETTE image appliqué (migrated) ET l'assistant hors d'office (codes affichés, ou TTL).
      def ready_for_app?(version, now: Time.now)
        File.exist?(migrated_path) && File.read(migrated_path, 128).to_s.split.first == version && handed_over?(now: now)
      rescue SystemCallError
        false
      end

      # Une seule installation à la fois (verrou noyau, rendu à la fin du processus même s'il meurt).
      def with_lock
        File.open(lock_path, File::RDWR | File::CREAT, 0o600) do |f|
          return :busy unless f.flock(File::LOCK_EX | File::LOCK_NB)

          yield
        end
      end

      # 48 caractères alphanumériques (≈ 285 bits) : accepté partout (MySQL, URL, shell), au-dessus du minimum de 32 de
      # Seuil::ProductionSecrets.
      def self.secret = SecureRandom.alphanumeric(48)

      private

      def write_stamp(path, at)
        tmp = "#{path}.tmp-#{Process.pid}"
        File.write(tmp, "#{at.strftime('%Y-%m-%dT%H:%M:%SZ')}\n", perm: 0o600)
        File.rename(tmp, path)
      end
    end
  end
end
