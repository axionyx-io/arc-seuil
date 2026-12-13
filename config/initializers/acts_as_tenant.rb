# frozen_string_literal: true

# Isolation stricte des entités (SECU-04, ADR-0003) : toute requête sur un modèle à tenant exige
# un tenant courant. Les accès inter-entités voulus passent exclusivement par CrossTenant::* et
# Kiosk::SiteScope (cop RuboCop Seuil/NoWithoutTenant).
ActsAsTenant.configure do |config|
  config.require_tenant = true
end
