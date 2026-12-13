# frozen_string_literal: true

# SEC-02 : alerte discrète quand un visiteur pré-annoncé ou arrivé correspond à la liste de surveillance de l'entité.
# Aucune donnée personnelle dans la table : seulement des références (nullifiées si l'entrée, le visiteur, la visite ou
# le passage disparaissent), le type de correspondance et l'état de traitement par la sécurité.
class CreateWatchlistAlerts < ActiveRecord::Migration[8.1]
  def change
    create_table :watchlist_alerts do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false, index: { unique: true }
      t.references :watchlist_entry, foreign_key: { on_delete: :nullify }
      t.references :visitor, foreign_key: { on_delete: :nullify }
      t.references :visit, foreign_key: { on_delete: :nullify }
      t.references :check_in, foreign_key: { on_delete: :nullify }
      t.string :trigger, limit: 16, null: false
      t.string :entry_kind, limit: 16, null: false
      t.string :match_kind, limit: 16, null: false
      t.decimal :score, precision: 4, scale: 3, null: false
      t.string :state, limit: 16, null: false, default: "open"
      t.references :handled_by, foreign_key: { to_table: :users }
      t.datetime :handled_at
      t.timestamps
    end
    add_index :watchlist_alerts, %i[tenant_id state]
  end
end
