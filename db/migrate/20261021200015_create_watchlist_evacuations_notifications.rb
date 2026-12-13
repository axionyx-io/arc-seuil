# frozen_string_literal: true

# Liste de surveillance (SEC-01…03), évacuations et appel nominal (URG-01…05), notifications (NOT-*).
class CreateWatchlistEvacuationsNotifications < ActiveRecord::Migration[8.1]
  def change
    create_table :watchlist_entries do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false
      t.text :first_name
      t.text :last_name
      t.text :company
      t.string :name_normalized, limit: 512
      t.string :kind, limit: 16, null: false
      t.text :reason
      t.datetime :reviewed_at
      t.timestamps
    end
    add_index :watchlist_entries, :public_id, unique: true
    add_index :watchlist_entries, [ :tenant_id, :name_normalized ]

    create_table :evacuations do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :site, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false
      t.datetime :started_at, null: false
      t.datetime :ended_at
      t.boolean :drill, null: false, default: false
      t.references :triggered_by, foreign_key: { to_table: :users }
      t.json :report
      t.timestamps
    end
    add_index :evacuations, :public_id, unique: true
    add_index :evacuations, [ :site_id, :started_at ]

    create_table :roll_call_marks do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :evacuation, null: false, foreign_key: true
      t.references :check_in, null: false, foreign_key: true
      t.datetime :marked_safe_at, null: false
      t.references :marked_by, foreign_key: { to_table: :users }
      t.string :assembly_point
      t.timestamps
    end
    add_index :roll_call_marks, [ :evacuation_id, :check_in_id ], unique: true

    create_table :notifications do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :visit, foreign_key: true
      t.string :channel, limit: 16, null: false
      t.text :recipient
      t.string :template, null: false
      t.string :locale, limit: 5, null: false, default: "fr"
      t.string :status, limit: 16, null: false, default: "queued"
      t.string :provider_ref
      t.text :error
      t.datetime :sent_at
      t.timestamps
    end
    add_index :notifications, [ :tenant_id, :status ]
  end
end
