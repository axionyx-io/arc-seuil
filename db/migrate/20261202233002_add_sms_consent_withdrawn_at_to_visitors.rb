# frozen_string_literal: true

# Décision d'Axionyx du 02/12 (libellé du carnet) : un retrait d'accord SMS montre son propre état (« Accord SMS retiré le
# … ») ; date seule, sans numéro, effacée avec le contact.
class AddSmsConsentWithdrawnAtToVisitors < ActiveRecord::Migration[8.1]
  def change
    add_column :visitors, :sms_consent_withdrawn_at, :datetime, precision: 6
  end
end
