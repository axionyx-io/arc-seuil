# frozen_string_literal: true

# Synchronisation de l'annuaire (INT-01) : date de désactivation d'un compte sorti ou désactivé dans l'annuaire.
class AddDeactivatedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :deactivated_at, :datetime, precision: 6, after: :last_synced_at
  end
end
