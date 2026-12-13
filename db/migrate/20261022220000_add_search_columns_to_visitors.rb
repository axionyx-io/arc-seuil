# frozen_string_literal: true

# Recherche dans le carnet d'adresses (VIS-10) : entreprise et nom de famille normalisés, chiffrés de façon
# déterministe comme name_normalized (égalité stricte en SQL, ADR-0005). Rétro-remplissage par une classe locale
# (sans portée d'entité ni rappels) : les valeurs sont déchiffrées puis normalisées en Ruby.
class AddSearchColumnsToVisitors < ActiveRecord::Migration[8.1]
  class MigrationVisitor < ActiveRecord::Base
    self.table_name = "visitors"
    encrypts :last_name, :company
    encrypts :company_normalized, :last_name_normalized, deterministic: true, downcase: true
  end

  def up
    add_column :visitors, :company_normalized, :string, limit: 512, after: :name_normalized
    add_column :visitors, :last_name_normalized, :string, limit: 512, after: :name_normalized
    add_index :visitors, %i[tenant_id company_normalized]
    add_index :visitors, %i[tenant_id last_name_normalized]
    MigrationVisitor.reset_column_information
    MigrationVisitor.find_each do |visitor|
      visitor.update_columns(company_normalized: normalize(visitor.company).presence, # rubocop:disable Rails/SkipsModelValidations
                             last_name_normalized: normalize(visitor.last_name).presence)
    end
  end

  def down
    remove_index :visitors, %i[tenant_id last_name_normalized]
    remove_index :visitors, %i[tenant_id company_normalized]
    remove_column :visitors, :last_name_normalized
    remove_column :visitors, :company_normalized
  end

  private

  def normalize(value) = I18n.transliterate(value.to_s).downcase.gsub(/[^a-z0-9]+/, " ").squish
end
