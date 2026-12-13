# frozen_string_literal: true

# Remplissage automatique des jetons de recherche du carnet (VIS-10, exigence d'Axionyx du
# 28/11 12h58, lot C) : par entité, la marque « terminé » (posée par VisitorSearchTokensJob ou la tâche
# seuil:visitors:search_tokens à la fin) et le dernier identifiant traité (reprise par lots). Aucune donnée personnelle.
class AddVisitorSearchTokensProgressToTenants < ActiveRecord::Migration[8.1]
  def change
    change_table :tenants, bulk: true do |t|
      t.datetime :visitor_search_tokens_ready_at
      t.bigint :visitor_search_tokens_last_id, null: false, default: 0
    end
  end
end
