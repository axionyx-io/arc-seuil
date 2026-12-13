# frozen_string_literal: true

# Règle 3 (docs/developpement.md, ADR-0004) : un jeton d'API est désigné par un identifiant public dans les URL et les réponses,
# jamais par son id séquentiel (DELETE /app/api_tokens/:id, hérité du lot 0, relevé au lot 3).
class AddPublicIdToApiTokens < ActiveRecord::Migration[8.1]
  def up
    add_column :api_tokens, :public_id, :string, limit: 36, after: :tenant_id
    select_values("SELECT id FROM api_tokens").each do |id|
      execute("UPDATE api_tokens SET public_id = #{quote(SecureRandom.uuid_v7)} WHERE id = #{id.to_i}")
    end
    change_column_null :api_tokens, :public_id, false
    add_index :api_tokens, :public_id, unique: true
  end

  def down
    remove_column :api_tokens, :public_id
  end
end
