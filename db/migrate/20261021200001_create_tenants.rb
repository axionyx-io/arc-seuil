# frozen_string_literal: true

# Entité cliente (société d'un groupe, locataire d'un bâtiment, client Cloud) — CDC §9, ADM-01.
class CreateTenants < ActiveRecord::Migration[8.1]
  def change
    create_table :tenants do |t|
      t.string :public_id, limit: 36, null: false
      t.string :name, null: false
      t.string :slug, null: false
      t.json :colors
      t.json :locales, null: false
      t.string :default_locale, limit: 5, null: false, default: "fr"
      t.json :privacy_text
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :tenants, :public_id, unique: true
    add_index :tenants, :slug, unique: true
  end
end
