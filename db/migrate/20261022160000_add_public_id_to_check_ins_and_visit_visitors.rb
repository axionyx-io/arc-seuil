# frozen_string_literal: true

# Identifiants publics (ADR-0004) des passages et des participations : charges utiles des QR d'arrivée
# (visit_visitor, KIO-03) et de sortie (check_in, KIO-07), jamais un identifiant séquentiel. Les lignes existantes
# reçoivent un UUID v7 avant la contrainte NOT NULL.
class AddPublicIdToCheckInsAndVisitVisitors < ActiveRecord::Migration[8.1]
  TABLES = %i[check_ins visit_visitors].freeze

  def up
    TABLES.each do |table|
      add_column table, :public_id, :string, limit: 36, after: :tenant_id
      select_values("SELECT id FROM #{table} WHERE public_id IS NULL").each do |id|
        execute "UPDATE #{table} SET public_id = #{quote(SecureRandom.uuid_v7)} WHERE id = #{id.to_i}"
      end
      change_column_null table, :public_id, false
      add_index table, :public_id, unique: true
    end
  end

  def down
    TABLES.each { |table| remove_column table, :public_id }
  end
end
