# frozen_string_literal: true

# Toutes les 15 minutes (REC-01) : visites dont la journée est finie → participants encore attendus « absents »
# (NoShows). Job de maintenance sans entité ; chaque entité sous sa propre portée.
class NoShowJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(now: Time.current)
    Tenant.active.find_each { |tenant| ActsAsTenant.with_tenant(tenant) { NoShows.mark!(now: now) } }
  end
end
