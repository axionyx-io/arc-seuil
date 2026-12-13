# frozen_string_literal: true

# Correspondance groupe d'annuaire → rôle, par entité (ADM-09, INT-01) : à la connexion et à la
# synchronisation, les rôles d'un collaborateur sont déduits de ses groupes.
class CreateGroupRoleMappings < ActiveRecord::Migration[8.1]
  def change
    create_table :group_role_mappings do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :role, null: false, foreign_key: true
      t.string :group_dn, null: false
      t.timestamps
    end
    add_index :group_role_mappings, [ :tenant_id, :group_dn, :role_id ], unique: true
  end
end
