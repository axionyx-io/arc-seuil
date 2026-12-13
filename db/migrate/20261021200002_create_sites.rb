# frozen_string_literal: true

# Site physique (accueil). Un site peut être partagé par plusieurs entités (ADM-02) : table site_tenants.
class CreateSites < ActiveRecord::Migration[8.1]
  def change
    create_table :sites do |t|
      t.string :public_id, limit: 36, null: false
      t.string :name, null: false
      t.text :address
      t.string :time_zone, null: false, default: "Europe/Zurich"
      t.time :auto_checkout_at
      t.timestamps
    end
    add_index :sites, :public_id, unique: true

    create_table :site_tenants do |t|
      t.references :site, null: false, foreign_key: true
      t.references :tenant, null: false, foreign_key: true
      t.json :settings
      t.boolean :primary, null: false, default: false
      t.timestamps
    end
    add_index :site_tenants, [ :site_id, :tenant_id ], unique: true
  end
end
