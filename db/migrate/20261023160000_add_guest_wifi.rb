# frozen_string_literal: true

# Wi-Fi invité (NOT-03, INT-04) : identifiant externe, système émetteur, révocation et mode de remise de l'identifiant ;
# SSID et phrase d'accès du site (adaptateur « DailyPassphrase », Q2), phrase chiffrée au repos.
class AddGuestWifi < ActiveRecord::Migration[8.1]
  def change
    change_table :wifi_credentials, bulk: true do |t|
      t.string :external_id, after: :check_in_id
      t.string :adapter, limit: 32, after: :external_id
      t.string :delivery, limit: 16, after: :sent_at
      t.datetime :revoked_at, precision: 6, after: :delivery
      t.index %i[tenant_id valid_until]
    end
    change_table :site_tenants, bulk: true do |t|
      t.string :wifi_ssid
      t.text :wifi_passphrase
      t.datetime :wifi_passphrase_updated_at, precision: 6
    end
  end
end
