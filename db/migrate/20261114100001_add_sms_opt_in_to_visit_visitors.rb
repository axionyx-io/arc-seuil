# frozen_string_literal: true

# Notification par SMS (NOT-07) : le visiteur choisit, par participation, de recevoir le rappel de la veille et l'accès
# Wi-Fi par SMS (choix relayé par l'hôte à la pré-annonce, numéro du visiteur obligatoire). Rien n'est envoyé par SMS
# sans ce choix, sauf l'alerte d'évacuation réelle (URG-07).
class AddSmsOptInToVisitVisitors < ActiveRecord::Migration[8.1]
  def change
    add_column :visit_visitors, :sms_opt_in, :boolean, null: false, default: false
  end
end
