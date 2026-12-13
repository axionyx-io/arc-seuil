# frozen_string_literal: true

# Toutes les heures : supprime les identifiants Wi-Fi 24 h après leur fin de validité (secret sans utilité au-delà,
# plan du lot 2 §2.8). Job de maintenance sans entité, chaque entité sous sa propre portée.
class WifiPurgeJob < ApplicationJob
  tenant_optional!
  queue_as :default

  # Toutes les entités, désactivées comprises : la promesse « supprimé à J+1 » vaut pour tous les secrets (G5 PC2).
  def perform(now: Time.current)
    Tenant.find_each do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        count = WifiCredential.where(valid_until: ...(now - GuestWifi::PURGE_AFTER)).delete_all
        Seuil::Audit.record("wifi.purged", tenant: tenant, actor: "maintenance", after: { "count" => count }) if count.positive?
      end
    end
  end
end
