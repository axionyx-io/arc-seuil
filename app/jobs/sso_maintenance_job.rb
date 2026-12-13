# frozen_string_literal: true

# Entretien de nuit de la connexion unique (INT-09) : rôles SSO sans connexion, domaines à reprouver (SsoMaintenance).
# Job global ; lectures hors portée par CrossTenant::SsoProviders, travail sous la portée de chaque entité.
class SsoMaintenanceJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform
    SsoMaintenance.run
  end
end
