# frozen_string_literal: true

# ADM-09 : une correspondance groupe AD → rôle est désignée par un identifiant public dans les URL, jamais par son id.
class AddPublicIdToGroupRoleMappings < ActiveRecord::Migration[8.1]
  def up
    add_column :group_role_mappings, :public_id, :string, limit: 36, after: :tenant_id
    select_values("SELECT id FROM group_role_mappings").each do |id|
      execute("UPDATE group_role_mappings SET public_id = #{quote(SecureRandom.uuid_v7)} WHERE id = #{id.to_i}")
    end
    change_column_null :group_role_mappings, :public_id, false
    add_index :group_role_mappings, :public_id, unique: true
  end

  def down
    remove_column :group_role_mappings, :public_id
  end
end
