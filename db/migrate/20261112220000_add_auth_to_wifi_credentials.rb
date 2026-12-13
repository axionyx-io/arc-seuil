# frozen_string_literal: true

# Type d'accès d'un identifiant Wi-Fi invité (INT-04, revue du 12/11, T10) : « wpa » (mot de passe du réseau, phrase du
# jour) ou « voucher » (bon d'accès individuel d'un contrôleur, réseau ouvert à portail, ex. UniFi). Le QR WIFI: et les
# libellés en dépendent.
class AddAuthToWifiCredentials < ActiveRecord::Migration[8.1]
  def change
    add_column :wifi_credentials, :auth, :string, limit: 16, null: false, default: "wpa"
  end
end
