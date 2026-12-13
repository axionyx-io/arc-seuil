# frozen_string_literal: true

# Double authentification obligatoire pour tous les comptes du back-office de l'entité (SECU-03, SECU-08 ; 2FA tous
# comptes, ajout Axionyx 27/11) : désactivée par défaut, une installation existante garde son comportement.
class AddTwoFactorRequiredToTenants < ActiveRecord::Migration[8.1]
  def change
    add_column :tenants, :two_factor_required, :boolean, null: false, default: false
  end
end
