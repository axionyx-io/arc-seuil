# frozen_string_literal: true

# Décision d'Axionyx du 02/12 21h33 (accord SMS PAR USAGE) : la case « Recevoir l'accès Wi-Fi par SMS » de la borne ne
# vaut que pour le SMS Wi-Fi de CETTE visite ; elle ne pose plus l'accord de la participation (rappel, exercice) ni aucun
# accord durable.
class AddSmsWifiConsentToVisitVisitors < ActiveRecord::Migration[8.1]
  def change
    add_column :visit_visitors, :sms_wifi_consent, :boolean, null: false, default: false
  end
end
