# frozen_string_literal: true

# Démarrage d'un processus Rails en RAILS_ENV=production depuis une spec : le .env de développement (compose,
# env_file) règle plusieurs domaines sur « fake », que la production refuse au démarrage (Seuil::Adapters
# .production_guard!). Ces valeurs, jamais factices, sont celles d'une installation sans système relié.
module ProductionAdapters
  ENV_NONE = {
    "SEUIL_DIRECTORY_ADAPTER" => "none", "SEUIL_ACCESS_CONTROL_ADAPTER" => "none", "SEUIL_INTRANET_ADAPTER" => "none",
    "SEUIL_SMS_ADAPTER" => "none", "SEUIL_TEAMS_ADAPTER" => "none", "SEUIL_MAILBOX_ADAPTER" => "none", "SEUIL_WIFI_ADAPTER" => "daily_passphrase",
    "SEUIL_PRINTING_ADAPTER" => "browser", "SEUIL_MESSAGING_ADAPTER" => "smtp"
  }.freeze
end
