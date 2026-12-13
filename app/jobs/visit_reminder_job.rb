# frozen_string_literal: true

# Rappels de la veille (VIS-14), toutes les 15 minutes : chaque entité active, sous sa portée.
class VisitReminderJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(now: Time.current)
    Tenant.active.find_each { |tenant| ActsAsTenant.with_tenant(tenant) { VisitReminder.run!(now: now) } }
  end
end
