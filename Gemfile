source "https://rubygems.org"

ruby file: ".ruby-version"

# --- Cœur ---------------------------------------------------------------------
gem "rails", "~> 8.1.4"
gem "propshaft"
gem "mysql2", "~> 0.5"
gem "puma", ">= 6.0"
gem "bootsnap", require: false
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Files de tâches, cache et temps réel sur MySQL : aucun Redis (ADR-0012)
gem "solid_cache"
gem "solid_queue"
gem "solid_cable"

# Traductions Rails (messages de validation, dates) en fr/de/en (ADR-0014)
gem "rails-i18n", "~> 8.1"

# Interface : Vue 3 + Vite (ADR-0013)
gem "vite_rails", "~> 3.0"

# Multi-tenant et autorisation (ADR-0003, ADR-0008)
gem "acts_as_tenant", "~> 2.3"
gem "pundit", "~> 2.5"

# Authentification : annuaire LDAP/AD, compte de secours, 2FA (ADR-0007)
gem "net-ldap", "~> 0.19"
gem "bcrypt", "~> 3.1"
gem "rotp", "~> 6.4"
# Connexion unique SAML 2.0 (INT-09) : réponses et assertions signées exigées ; 1.18+ corrige les failles de 2025
# (contournement de signature par l'analyse XML).
gem "ruby-saml", "~> 1.18"

# Documents : PDF, QR codes, calendriers
gem "prawn", "~> 2.5"
gem "prawn-table", "~> 0.2"
gem "rqrcode", "~> 3.0"
gem "icalendar", "~> 2.14"
# Import de visiteurs depuis Excel (VIS-07) ; seule gem ajoutée au lot 1 (plan §2.2). roo 3 pour rubyzip ≥ 3.4
# (CVE-2026-85396, traversée de chemin dans rubyzip < 3.4.0).
gem "roo", "~> 4.0"
gem "rubyzip", ">= 3.4.0"

# Sécurité : limitation de débit (SECU-08)
gem "rack-attack", "~> 6.7"

# API documentée OpenAPI 3 (ADR-0020)
gem "rswag-api"
gem "rswag-ui"

# Fichiers : variantes d'images
gem "image_processing", "~> 2.0", ">= 2.0.3"
# Appelée directement (VisitorPhoto, ParcelDesk, ImageBudget, WalletPass) : image_processing 2.x ne la tire plus.
gem "ruby-vips", "~> 2.3"
# Stockage objet S3 compatible chiffré (PERF-06, édition Cloud) ; licence Apache-2.0.
gem "aws-sdk-s3", "~> 1.247", require: false

# Déploiement Cloud (gabarit, non utilisé en Community)
gem "kamal", require: false
gem "thruster", require: false

group :development, :test do
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"
  gem "dotenv-rails"
  gem "rspec-rails", "~> 8.1"
  gem "factory_bot_rails"
  gem "faker"
  gem "rswag-specs"
  gem "bundler-audit", require: false
  gem "brakeman", require: false
  gem "rubocop-rails-omakase", require: false
  gem "rubocop-rspec", require: false
  gem "i18n-tasks", "~> 1.2"
end

group :development do
  gem "web-console"
  gem "foreman", require: false
  gem "rails-erd", require: false
  gem "listen"
end

group :test do
  gem "capybara"
  gem "capybara-playwright-driver"
  gem "simplecov", require: false
  gem "simplecov-cobertura", require: false
  gem "shoulda-matchers"
  gem "rails-controller-testing"
  gem "webmock"
  # Lecture des PDF générés (exports, étiquettes, liste d'urgence) : texte et dimensions vérifiés (lot 2).
  gem "pdf-reader", "~> 2.16"
end
