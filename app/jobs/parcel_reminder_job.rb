# frozen_string_literal: true

# Relances des colis non retirés (OPT-01), toutes les heures : chaque entité active, sous sa portée.
class ParcelReminderJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(now: Time.current)
    Tenant.active.find_each { |tenant| ActsAsTenant.with_tenant(tenant) { ParcelReminder.run!(now: now) } }
  end
end
