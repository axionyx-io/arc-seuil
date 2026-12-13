require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = config.public_file_server.headers.to_h.merge("cache-control" => "public, max-age=#{1.year.to_i}")

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Fichiers : disque chiffré (Community, par défaut) ou stockage objet S3 compatible chiffré (« cloud », PERF-06 :
  # plusieurs conteneurs web et workers sans disque commun). Toute autre valeur refuse le démarrage.
  storage = ENV.fetch("SEUIL_STORAGE_SERVICE", "local")
  raise ArgumentError, "SEUIL_STORAGE_SERVICE inconnu : #{storage} (local ou cloud)" unless %w[local cloud].include?(storage)

  config.active_storage.service = storage.to_sym

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  config.assume_ssl = ENV.fetch("SEUIL_ASSUME_SSL", "true") == "true"

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  # HTTPS obligatoire, HSTS (SECU-02) ; la sonde /up reste joignable en clair par le reverse proxy.
  config.force_ssl = ENV.fetch("SEUIL_FORCE_SSL", "true") == "true"
  config.ssl_options = { hsts: { expires: 1.year, subdomains: false }, redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Skip http-to-https redirect for the default health check endpoint.

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  # Journaux structurés JSON (ADR-0017), une ligne par événement, identifiant de requête en champ.
  require "seuil/json_log_formatter"
  config.logger = ActiveSupport::TaggedLogging.logger(STDOUT, formatter: Seuil::JsonLogFormatter.new)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store

  # Replace the default in-process and non-durable queuing backend for Active Job.
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  # config.action_mailer.raise_delivery_errors = false

  # Messagerie (INT-03) : relais SMTP interne ou Microsoft 365, paramétré par l'environnement.
  config.action_mailer.delivery_method = :smtp
  config.action_mailer.smtp_settings = {
    address: ENV.fetch("SMTP_HOST", "localhost"), port: ENV.fetch("SMTP_PORT", 587).to_i,
    user_name: ENV["SMTP_USER"].presence, password: ENV["SMTP_PASSWORD"].presence,
    authentication: ENV["SMTP_USER"].present? ? :login : nil, enable_starttls_auto: ENV.fetch("SMTP_STARTTLS", "true") == "true"
  }.compact
  # Liens des e-mails (invitations, liens visiteur) sur l'hôte servi, en HTTPS ; une seule définition (G5 B14 : un reste
  # du gabarit Rails, host « example.com », l'écrasait). Preuve : spec/security/production_config_spec.rb.
  config.action_mailer.default_url_options = { host: ENV.fetch("SEUIL_HOST", "localhost"), protocol: "https" }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Protection DNS rebinding et en-tête Host forgé (G5 PC1) : seuls SEUIL_HOST et SEUIL_EXTRA_HOSTS sont servis ;
  # la sonde /up reste joignable par l'orchestrateur, quel que soit l'hôte.
  require_relative "../../lib/seuil/hosts"
  config.hosts = Seuil::Hosts.from_env
  config.host_authorization = { exclude: ->(request) { %w[/up /up/jobs].include?(request.path) } }
end
