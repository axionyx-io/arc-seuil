# frozen_string_literal: true

# Kiosque (tablette) lié à un site, authentifié par un jeton d'appareil stocké en empreinte (SECU-05, ADM-11).
class CreateKiosks < ActiveRecord::Migration[8.1]
  def change
    create_table :kiosks do |t|
      t.string :public_id, limit: 36, null: false
      t.references :site, null: false, foreign_key: true
      t.string :name, null: false
      t.string :device_token_digest, limit: 64
      t.string :activation_code_digest, limit: 64
      t.datetime :activation_expires_at
      t.datetime :activated_at
      t.datetime :revoked_at
      t.datetime :last_seen_at
      t.string :printer_name
      t.string :user_agent
      t.timestamps
    end
    add_index :kiosks, :public_id, unique: true
    add_index :kiosks, :device_token_digest, unique: true
    add_index :kiosks, :activation_code_digest, unique: true
  end
end
