# frozen_string_literal: true

# Prolonge chaque jour l'horizon des séries de visites (VIS-06) : 90 jours glissants. Job de maintenance sans
# entité ; chaque série est traitée sous la portée de sa propre entité. Une racine annulée seule continue de porter
# la série ; une série entière annulée est marquée « ended » (VisitChange) et n'est plus prolongée.
class RecurringVisitsJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform
    Tenant.active.find_each do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        Visit.where(recurrence_parent_id: nil).where.not(recurrence: nil).find_each do |parent|
          VisitRecurrence.extend!(parent)
        end
      end
    end
  end
end
