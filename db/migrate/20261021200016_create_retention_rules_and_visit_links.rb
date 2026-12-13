# frozen_string_literal: true

# Règles de rétention par type de donnée et par entité (ADM-12, RGPD-01/02) ; liens signés envoyés
# au visiteur, à usage limité et avec expiration (SECU-09, espace /visit/:token).
class CreateRetentionRulesAndVisitLinks < ActiveRecord::Migration[8.1]
  def change
    create_table :retention_rules do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :data_type, limit: 32, null: false
      t.integer :days, null: false
      t.datetime :last_purge_at
      t.timestamps
    end
    add_index :retention_rules, [ :tenant_id, :data_type ], unique: true

    create_table :visit_links do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :visit, null: false, foreign_key: true
      t.references :visitor, foreign_key: true
      t.string :purpose, limit: 16, null: false
      t.string :token_digest, limit: 64, null: false
      t.integer :uses_left, null: false, default: 1
      t.datetime :expires_at, null: false
      t.datetime :used_at
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :visit_links, :token_digest, unique: true
    add_index :visit_links, [ :visit_id, :purpose ]
  end
end
