# frozen_string_literal: true

# Chaque minute (point 18 de la V2) : les versions de tablette programmées dont l'heure est passée deviennent
# « publiées » et sont journalisées (KioskPublication.promote_due!). La tablette n'attend pas cette tâche : la version
# effective est calculée à chaque lecture. Job de maintenance sans entité ; chaque entité sous sa propre portée.
class KioskReleaseTickJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(now: Time.current)
    Tenant.active.find_each do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        KioskRelease.where(state: "scheduled").where(publish_at: ..now).distinct.pluck(:site_id).each do |site_id|
          KioskRelease.transaction { KioskPublication.promote_due!(Site.find(site_id), now: now) }
        end
      end
    end
  end
end
