# frozen_string_literal: true

# Toutes les 5 minutes (REC-08) : départ automatique du soir sur chaque site qui l'a réglé (AutoCheckout). Job de
# maintenance sans entité ; chaque entité sous sa propre portée.
class AutoCheckoutJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(now: Time.current)
    Tenant.active.find_each { |tenant| ActsAsTenant.with_tenant(tenant) { AutoCheckout.run!(now: now) } }
  end
end
