# frozen_string_literal: true

# Verrouillage durable des comptes locaux de secours (SECU-08, décision d'Axionyx du 16/11 19h06) : échecs consécutifs
# (mot de passe ou TOTP) et heure du verrouillage ; jamais utilisés pour un compte de l'annuaire ou de la connexion unique.
class AddLockoutToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :failed_logins, :integer, null: false, default: 0
    add_column :users, :locked_at, :datetime, precision: 6
  end
end
