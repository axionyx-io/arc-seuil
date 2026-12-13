# frozen_string_literal: true

# Démonstration seulement (refonte visuelle 27/11, points 9 et 18 ; ADR-0028, addendum « Démonstration : SMS remplacé par
# un e-mail ») : un SMS de l'instance de démonstration est remis par e-mail ; son texte est gardé, CHIFFRÉ, pour l'aperçu
# de « Envois » (jamais pour un SMS hors démonstration), avec l'adresse de la personne (chiffrée) et le résultat court du
# relais réel par l'API arc-notifications. Supprimés avec la ligne (rétention, RGPD-04).
class AddDemoSmsToNotifications < ActiveRecord::Migration[8.1]
  def change
    change_table :notifications, bulk: true do |t|
      t.text :demo_body
      t.text :demo_email
      t.string :demo_relay, limit: 32
    end
  end
end
