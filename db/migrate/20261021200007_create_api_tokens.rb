# frozen_string_literal: true

# Jetons de l'API /api/v1, un par entité et par usage ; le jeton n'est montré qu'une fois, seule
# son empreinte SHA-256 est stockée (ADR-0020).
class CreateApiTokens < ActiveRecord::Migration[8.1]
  def change
    create_table :api_tokens do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :name, null: false
      t.string :token_digest, limit: 64, null: false
      t.json :scopes, null: false
      t.datetime :expires_at
      t.datetime :revoked_at
      t.datetime :last_used_at
      t.references :created_by, foreign_key: { to_table: :users }
      t.timestamps
    end
    add_index :api_tokens, :token_digest, unique: true
    add_index :api_tokens, [ :tenant_id, :name ], unique: true
  end
end
