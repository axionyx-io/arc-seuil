# frozen_string_literal: true

# Synchronisation de l'annuaire (INT-01) : toutes les heures (config/recurring.yml) et à la demande d'un
# administrateur. Job global, sans entité : tout passe par CrossTenant::DirectorySync (exception nommée).
class DirectorySyncJob < ApplicationJob
  tenant_optional!
  queue_as :default

  # authorized_tenant_ids : entités où le demandeur a roles.manage, ou "all" (administrateur de la plateforme).
  def perform(requested_by: nil, force: false, authorized_tenant_ids: [])
    scope = authorized_tenant_ids == "all" ? :all : Array(authorized_tenant_ids).map(&:to_i)
    CrossTenant::DirectorySync.run(actor: requested_by || "directory", force: force,
                                   trigger: requested_by ? "manual" : "schedule", authorized_tenant_ids: scope)
  end
end
