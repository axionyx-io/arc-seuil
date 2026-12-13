# frozen_string_literal: true

# Sessions du back-office /app (cookie signé → token_digest). tenant_id = entité choisie pour la session.
class CreateSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.references :tenant, foreign_key: true
      t.string :token_digest, limit: 64, null: false
      t.string :ip, limit: 45
      t.string :user_agent
      t.datetime :expires_at, null: false
      t.timestamps
    end
    add_index :sessions, :token_digest, unique: true
  end
end
