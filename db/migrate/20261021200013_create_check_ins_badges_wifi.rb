# frozen_string_literal: true

# Passage réel d'un visiteur (arrivée/départ, REC-01/04), badge de contrôle d'accès (REC-05/06, INT-02
# avec file de reprise) et identifiant Wi-Fi invité (NOT-03, INT-04).
class CreateCheckInsBadgesWifi < ActiveRecord::Migration[8.1]
  def change
    create_table :check_ins do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :visit, null: false, foreign_key: true
      t.references :visitor, null: false, foreign_key: true
      t.references :site, null: false, foreign_key: true
      t.references :kiosk, foreign_key: true
      t.datetime :arrived_at, null: false
      t.datetime :left_at
      t.string :origin, limit: 16, null: false, default: "kiosk"
      t.text :data
      t.timestamps
    end
    add_index :check_ins, [ :site_id, :arrived_at ]
    add_index :check_ins, [ :tenant_id, :left_at ]

    create_table :badges do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :check_in, null: false, foreign_key: true
      t.string :external_ref
      t.string :access_profile
      t.datetime :issued_at
      t.datetime :deactivated_at
      t.string :sync_state, limit: 16, null: false, default: "pending"
      t.text :sync_error
      t.integer :attempts, null: false, default: 0
      t.timestamps
    end
    add_index :badges, [ :tenant_id, :sync_state ]

    create_table :wifi_credentials do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :check_in, null: false, foreign_key: true
      t.string :ssid, null: false
      t.string :username, null: false
      t.text :password
      t.datetime :valid_from, null: false
      t.datetime :valid_until, null: false
      t.datetime :sent_at
      t.timestamps
    end
  end
end
