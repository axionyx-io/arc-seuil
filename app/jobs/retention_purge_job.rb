# frozen_string_literal: true

# Purge de conservation (RGPD-02) : chaque entité, désactivées comprises, sous sa propre portée ; ou une seule entité
# (« Purger maintenant » de l'administrateur). Comptes journalisés (purge.executed), jamais un nom.
class RetentionPurgeJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(tenant = nil, now: Time.current)
    (tenant ? [ tenant ] : Tenant.all).each do |each_tenant|
      ActsAsTenant.with_tenant(each_tenant) do
        RetentionRule.install_defaults!(each_tenant)
        # Les statistiques survivent aux visites (RGPD-02) : tout jour passé est agrégé avant d'être purgé.
        Statistics.catch_up!(today: now.to_date)
        ContractorHours.catch_up!(today: now.to_date) # STA-05 : heures des intervenants par entreprise, sans nom
        RetentionPurge.new(now: now).run!
      rescue StandardError => e
        # Une entité en erreur n'empêche jamais la purge des suivantes (G5 PC2 lot 3) : échec journalisé, sans nom.
        Rails.logger.error({ event: "purge.failed", tenant: each_tenant.public_id, error: e.class.name }.to_json)
        Seuil::Audit.record("purge.failed", tenant: each_tenant, actor: "retention", subject: each_tenant, after: { "reason" => e.class.name })
      end
    end
  end
end
