# frozen_string_literal: true

# Phrase Wi-Fi du jour (revue de contrôle du PC2) : phrase générée en attente d'activation (affichée à
# l'administrateur avant de devenir active) et empreintes des dernières phrases (refus d'une phrase déjà utilisée).
class AddWifiPassphraseHistoryToSiteTenants < ActiveRecord::Migration[8.1]
  def change
    add_column :site_tenants, :wifi_passphrase_pending, :text
    add_column :site_tenants, :wifi_passphrase_digests, :json
  end
end
