# frozen_string_literal: true

# V2-14 : supprimer un type de visiteur le RETIRE ; la tablette le sert jusqu'à la
# publication suivante et les invitations en cours marchent encore. L'identifiant (`key`) reste unique parmi les types
# ACTIFS de l'entité, garanti par la base (colonne générée, NULL une fois retiré) : un type du même nom peut être recréé.
class AddRetiredAtToVisitorTypes < ActiveRecord::Migration[8.1]
  def up
    add_column :visitor_types, :retired_at, :datetime
    add_column :visitor_types, :active_key, :virtual, type: :string, limit: 64,
                                                      as: "(case when (`retired_at` is null) then `key` end)", stored: true
    add_index :visitor_types, %i[tenant_id active_key], unique: true
    remove_index :visitor_types, %i[tenant_id key]
    add_index :visitor_types, %i[tenant_id key]
  end

  # Réversible tant qu'aucun identifiant n'a été repris : sinon l'index unique d'origine est refusé par la base.
  def down
    remove_index :visitor_types, %i[tenant_id key]
    add_index :visitor_types, %i[tenant_id key], unique: true
    remove_index :visitor_types, %i[tenant_id active_key]
    remove_column :visitor_types, :active_key
    remove_column :visitor_types, :retired_at
  end
end
