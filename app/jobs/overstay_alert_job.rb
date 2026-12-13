# frozen_string_literal: true

# Alertes de dépassement de l'heure prévue (REC-09), toutes les 5 minutes : chaque entité active, sous sa portée.
class OverstayAlertJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(now: Time.current)
    Tenant.active.find_each { |tenant| ActsAsTenant.with_tenant(tenant) { OverstayAlert.run!(now: now) } }
  end
end
