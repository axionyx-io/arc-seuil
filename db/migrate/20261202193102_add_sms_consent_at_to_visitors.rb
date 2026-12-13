# frozen_string_literal: true

# Seuil V2, décision 3 d'Axionyx (19h50) : en installation interne, l'accord SMS se recueille à la tablette lors de la
# première arrivée et VAUT pour les rappels suivants. L'accord donné est gardé sur le contact (date seule, retirable,
# effacé avec lui) et repris par toute nouvelle participation de ce visiteur.
class AddSmsConsentAtToVisitors < ActiveRecord::Migration[8.1]
  def change
    add_column :visitors, :sms_consent_at, :datetime, precision: 6
  end
end
