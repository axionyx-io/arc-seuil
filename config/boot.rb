ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)

# Installation par l'assistant (compose.community.yaml, docs/installation-assistant.md) : la configuration et les
# secrets vivent dans /config/seuil.env (volume seuil_config), lu ici pour tout processus Rails, sans écraser
# l'environnement déjà fixé. Le mot de passe du compte de migration vit à part (/migration/migration.env, volume
# seuil_migration, ADR-0006) : lu seulement là où SEUIL_MIGRATION_FILE est fixé (services installer et migrate), jamais
# dans web ni jobs, qui ne montent pas ce volume ; root MySQL n'entre jamais dans ENV. Sans ces variables, rien ne change.
if ENV["SEUIL_CONFIG_FILE"].to_s != "" || ENV["SEUIL_MIGRATION_FILE"].to_s != ""
  require_relative "../lib/seuil/env_file"
  Seuil::EnvFile.load_into(ENV, ENV["SEUIL_CONFIG_FILE"], except: %w[MYSQL_ROOT_PASSWORD SEUIL_DATABASE_ADMIN_PASSWORD])
  Seuil::EnvFile.load_into(ENV, ENV["SEUIL_MIGRATION_FILE"], except: %w[MYSQL_ROOT_PASSWORD])
end

require "bundler/setup" # Set up gems listed in the Gemfile.
require "bootsnap/setup" # Speed up boot time by caching expensive operations.
