# frozen_string_literal: true

# Collaborateur synchronisé depuis l'annuaire (ad_guid) ou compte local de secours (source = local, TOTP).
# Table globale : les rôles sont portés par entité dans role_assignments (CDC §4).
class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :public_id, limit: 36, null: false
      t.string :ad_guid, limit: 64
      t.string :login, null: false
      t.string :name, null: false
      t.string :email
      t.string :department
      t.text :phone
      t.references :manager, foreign_key: { to_table: :users }
      t.string :source, limit: 16, null: false, default: "ldap"
      t.boolean :active, null: false, default: true
      t.string :password_digest
      t.text :otp_secret
      t.text :otp_backup_codes
      t.datetime :otp_enabled_at
      t.datetime :last_login_at
      t.datetime :last_synced_at
      t.timestamps
    end
    add_index :users, :public_id, unique: true
    add_index :users, :ad_guid, unique: true
    add_index :users, :login, unique: true
    add_index :users, :email
  end
end
