# frozen_string_literal: true

# Pièces jointes de l'invitation selon le type (VIS-04) : documentation sécurité (règlement « safety ») envoyée aux
# intervenants ; le type installé « contractor » l'envoie par défaut.
class AddSendSafetyDocsToVisitorTypes < ActiveRecord::Migration[8.1]
  def up
    add_column :visitor_types, :send_safety_docs, :boolean, null: false, default: false, after: :send_policy
    execute "UPDATE visitor_types SET send_safety_docs = TRUE WHERE `key` = 'contractor'"
  end

  def down
    remove_column :visitor_types, :send_safety_docs
  end
end
