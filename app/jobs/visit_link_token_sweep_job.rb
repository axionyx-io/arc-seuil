# frozen_string_literal: true

# Toutes les 15 minutes : oublie les jetons de lien visiteur gardés (VisitLink#url_token) qui ne
# servent plus : échéance passée, lien révoqué ou épuisé, visite finie ou plus attendue. Job de maintenance sans entité,
# chaque entité sous sa propre portée ; compte seulement, jamais un jeton.
class VisitLinkTokenSweepJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(now: Time.current)
    Tenant.find_each do |tenant|
      ActsAsTenant.with_tenant(tenant) { VisitLink.forget_spent_tokens!(now: now) }
    end
  end
end
