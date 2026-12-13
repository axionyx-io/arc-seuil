require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_view/railtie"
require "action_cable/engine"
# require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Seuil
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    # seuil/installer et seuil/env_file.rb : assistant d'installation, Ruby pur chargé hors Rails (bin/seuil-boot,
    # config/boot.rb) ; jamais chargés par Zeitwerk (server.rb est un script qui démarre un serveur).
    config.autoload_lib(ignore: %w[assets tasks rubocop active_storage seuil/version.rb seuil/installer seuil/env_file.rb seuil/mysql_cli_password.rb])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Arc Seuil : application en UTC, fuseau horaire porté par chaque site (§9).
    config.time_zone = "UTC"

    # SECU-02 / SECU-07 : fonctions du navigateur refusées par défaut ; la caméra reste permise à l'origine (lecture des
    # QR au kiosque et au poste d'accueil). Rails n'émet que l'ancien en-tête Feature-Policy : celui-ci est posé tel quel.
    require_relative "../lib/seuil/static_headers"
    config.action_dispatch.default_headers["Permissions-Policy"] = Seuil::StaticHeaders::PERMISSIONS
    # Isolation contre les attaques par canal auxiliaire (Spectre) : ni fenêtre ni ressource partagée avec une autre origine.
    config.action_dispatch.default_headers["Cross-Origin-Opener-Policy"] = "same-origin"
    config.action_dispatch.default_headers["Cross-Origin-Resource-Policy"] = "same-origin"
    # Fichiers publics (pages hors ligne et d'erreur, scripts, ressources Vite) : mêmes protections (lib/seuil/static_headers.rb).
    config.public_file_server.headers = Seuil::StaticHeaders.headers(File.expand_path("../public", __dir__))
    # Et toute réponse rendue hors contrôleur (pages d'erreur, refus 429, ressources) : filet en tête de la pile Rack ;
    # pas en développement, où les pages d'erreur détaillées de Rails ont besoin de leurs styles et scripts en ligne.
    unless Rails.env.development?
      config.middleware.insert_before 0, Seuil::SecurityHeaders, File.expand_path("../public", __dir__)
    end
    config.active_record.default_timezone = :utc

    # Interface en français par défaut ; allemand et anglais fournis (KIO-02, §7.5).
    # Langues = fichiers de traduction présents (KIO-02, CDC « ajout d'une langue par simple fichier de traduction » ;
    # audit de recette du 17/11) : config/locales/<code>.yml, nom entier de deux lettres (Seuil::Locales). Côté
    # interface : app/frontend/locales/<code>.json (lib/i18n.ts, même règle). docs/developpement.md.
    require_relative "../lib/seuil/locales"
    config.i18n.available_locales = Seuil::Locales.from_files(Dir[File.expand_path("locales/*.yml", __dir__)])
    config.i18n.default_locale = :fr
    config.i18n.fallbacks = [ :fr ]

    # Le schéma est dumpé en SQL : il porte des triggers (journal d'audit ajout seul, ADR-0006).
    config.active_record.schema_format = :sql
    ActiveRecord::Tasks::DatabaseTasks.structure_dump_flags = %w[--no-tablespaces --skip-comments]

    # Chiffrement Active Record (SECU-01) : clés fournies par l'environnement, jamais de
    # donnée en clair tolérée dans une colonne chiffrée.
    config.active_record.encryption.primary_key = ENV["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"]
    config.active_record.encryption.deterministic_key = ENV["ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY"]
    config.active_record.encryption.key_derivation_salt = ENV["ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"]
    config.active_record.encryption.support_unencrypted_data = false
    config.active_record.encryption.extend_queries = true

    # Une pièce jointe ne réécrit pas son enregistrement (updated_at) : les signatures sont en ajout seul (KIO-05).
    config.active_storage.touch_attachment_records = false

    # « Vary: Accept-Encoding » sur toute réponse compressible, quel que soit le Vary posé plus bas (Thruster compresse
    # mais ne le complète pas ; lot du 11/12, item 12). Le plus à l'extérieur : pages d'erreur et refus 429 compris.
    require_relative "../lib/seuil/vary_encoding"
    config.middleware.insert_before 0, Seuil::VaryEncoding

    # Plafond de taille des requêtes avant toute lecture du corps (relecture b18).
    require_relative "../lib/seuil/body_limit"
    config.middleware.insert_after ActionDispatch::Executor, Seuil::BodyLimit
    # Aucun temps de traitement exposé (X-Runtime) : audit neutre du 26/11, sécurité visible.
    config.middleware.delete Rack::Runtime
    # Mode démonstration : aucune requête servie tant que le contrôle des entités fictives n'a pas abouti (Seuil::Demo).
    require_relative "../lib/seuil/demo"
    config.middleware.insert_after Seuil::BodyLimit, Seuil::Demo::Gate

    # Tâches de fond sur MySQL (Solid Queue), cache sur MySQL (Solid Cache).
    config.active_job.queue_adapter = :solid_queue
    config.solid_queue.connects_to = { database: { writing: :queue } }

    # Adaptateurs, sérialiseurs et politiques vivent sous app/ (chargés automatiquement).
    config.generators do |g|
      g.test_framework :rspec, fixtures: false, view_specs: false, helper_specs: false, routing_specs: false
      g.system_tests = nil
      g.factory_bot dir: "spec/factories"
    end
  end
end
