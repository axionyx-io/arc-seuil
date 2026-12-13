# frozen_string_literal: true

# Profil visiteur réutilisable (VIS-10). Champs personnels chiffrés (SECU-01) ; name_normalized est
# chiffré de façon déterministe pour la recherche par égalité (CDC §9, règles de modélisation).
class CreateVisitors < ActiveRecord::Migration[8.1]
  def change
    create_table :visitors do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false
      t.text :first_name
      t.text :last_name
      t.text :company
      t.text :email
      t.text :phone
      t.string :name_normalized, limit: 512
      t.references :owner_user, foreign_key: { to_table: :users }
      t.text :custom_fields
      t.timestamps
    end
    add_index :visitors, :public_id, unique: true
    add_index :visitors, [ :tenant_id, :name_normalized ]
    add_index :visitors, [ :tenant_id, :owner_user_id ]
  end
end
