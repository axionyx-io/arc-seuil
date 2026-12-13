# frozen_string_literal: true

# Rôles : quatre rôles intégrés (tenant_id NULL) portant des permissions fines ; rôles personnalisés
# par entité en v1.x (ADM-09). Attribution par entité dans role_assignments (manuelle ou groupe AD).
class CreateRoles < ActiveRecord::Migration[8.1]
  def change
    create_table :roles do |t|
      t.references :tenant, foreign_key: true
      t.string :key, limit: 64, null: false
      t.json :name_i18n, null: false
      t.json :permissions, null: false
      t.timestamps
    end
    add_index :roles, [ :tenant_id, :key ], unique: true

    create_table :role_assignments do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.references :role, null: false, foreign_key: true
      t.string :source, limit: 16, null: false, default: "manual"
      t.string :ad_group_dn
      t.timestamps
    end
    add_index :role_assignments, [ :tenant_id, :user_id, :role_id ], unique: true
    add_index :role_assignments, [ :tenant_id, :user_id ]
  end
end
