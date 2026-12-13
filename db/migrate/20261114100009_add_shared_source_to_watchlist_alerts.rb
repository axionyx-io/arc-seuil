# frozen_string_literal: true

# Liste de surveillance partagée entre les entités d'un même site (SEC-04) : une alerte peut venir de la liste d'une
# AUTRE entité du site (les deux l'ont activé). L'alerte, chez l'entité visitée, ne garde rien de l'entrée de l'autre :
# l'entité d'origine et une empreinte de l'entrée (doublons) seulement.
class AddSharedSourceToWatchlistAlerts < ActiveRecord::Migration[8.1]
  def change
    add_column :watchlist_alerts, :shared_source_tenant_id, :bigint
    add_column :watchlist_alerts, :shared_entry_digest, :string, limit: 64
  end
end
