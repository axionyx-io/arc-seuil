# frozen_string_literal: true

# Agrégats quotidiens des statistiques (STA-01 à 05) : chaque nuit, pour chaque entité, hier (recalculé) et tout jour
# passé encore sans agrégats. Chaque entité sous sa propre portée ; aucune donnée de visiteur.
class StatisticsJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(today: Date.current)
    Tenant.find_each do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        Statistics.catch_up!(today: today)
        Statistics.store!(today - 1)
        # « Aujourd'hui » est le jour UTC du serveur : pour un site à l'ouest d'UTC, la veille locale n'est pas finie à
        # 3 h UTC. L'avant-veille est donc recalculée aussi (revue 7f1de4b, LOW) : ses visites existent toujours (rétention
        # des visites de 30 jours au moins, RetentionRule::BOUNDS), le recalcul ne perd rien.
        Statistics.store!(today - 2)
        Statistics.backfill_hours! # STA-04 : jours agrégés avant les heures d'affluence
        ContractorHours.catch_up!(today: today) # STA-05 : heures des intervenants par entreprise
        ContractorHours.store!(today - 1)
        ContractorHours.store!(today - 2)
      rescue StandardError => e
        Rails.logger.error({ event: "statistics.failed", tenant: tenant.public_id, error: e.class.name }.to_json)
      end
    end
  end
end
