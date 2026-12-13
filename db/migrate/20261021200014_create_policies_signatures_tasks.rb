# frozen_string_literal: true

# Règlements versionnés par langue (ADM-07), signatures avec expiration (KIO-05, VIS-05), tâches de
# l'intervenant (VIS-11).
class CreatePoliciesSignaturesTasks < ActiveRecord::Migration[8.1]
  def change
    create_table :policies do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false
      t.string :kind, limit: 16, null: false
      t.json :title_i18n, null: false
      t.json :body_i18n, null: false
      t.integer :version, null: false, default: 1
      t.integer :validity_days, null: false, default: 365
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :policies, :public_id, unique: true
    add_index :policies, [ :tenant_id, :kind, :version ], unique: true

    create_table :signatures do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :visitor, null: false, foreign_key: true
      t.references :policy, null: false, foreign_key: true
      t.integer :policy_version, null: false
      t.datetime :signed_at, null: false
      t.datetime :expires_at, null: false
      t.references :check_in, foreign_key: true
      t.string :via, limit: 16, null: false, default: "kiosk"
      t.timestamps
    end
    add_index :signatures, [ :visitor_id, :policy_id, :expires_at ]

    create_table :tasks do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :visit, null: false, foreign_key: true
      t.json :label_i18n, null: false
      t.string :kind, limit: 16, null: false, default: "checklist"
      t.boolean :required, null: false, default: true
      t.datetime :confirmed_at
      t.string :confirmed_via, limit: 16
      t.timestamps
    end
  end
end
