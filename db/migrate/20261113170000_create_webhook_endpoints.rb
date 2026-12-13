# frozen_string_literal: true

# Webhooks sortants signés (INT-08) : points de terminaison par entité (URL, secret chiffré, événements choisis) et
# livraisons (une par événement et par point, état, essais), sans donnée personnelle dans la charge utile.
class CreateWebhookEndpoints < ActiveRecord::Migration[8.1]
  def change
    create_table :webhook_endpoints do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.string :url, null: false, limit: 500
      t.text :secret, null: false
      t.json :events, null: false
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :webhook_endpoints, :public_id, unique: true

    create_table :webhook_deliveries do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :webhook_endpoint, null: false, foreign_key: true
      t.string :event, null: false, limit: 40
      t.json :payload, null: false
      t.string :status, null: false, limit: 16, default: "queued"
      t.integer :attempts, null: false, default: 0
      t.string :last_error, limit: 80
      t.datetime :delivered_at
      t.timestamps
    end
    add_index :webhook_deliveries, :public_id, unique: true
  end
end
