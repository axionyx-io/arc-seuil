# frozen_string_literal: true

# Seuil V2 point 6b : « Inclure le motif dans l'invitation », réglage d'entité désactivé par
# défaut (NOT-04, motif potentiellement sensible) ; activé, le motif est dans l'e-mail ET dans le rendez-vous.
class AddIncludePurposeToTenants < ActiveRecord::Migration[8.1]
  def change
    add_column :tenants, :include_purpose, :boolean, null: false, default: false
  end
end
