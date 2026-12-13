# frozen_string_literal: true

# Envoi remis à un adaptateur SIMULÉ (SMS, Teams) sur l'instance de démonstration (SEUIL_DEMO_MODE=1) : « Envois », la
# borne et l'écran d'urgence le disent « simulé », jamais « envoyé » comme un vrai message (audit neutre du 26/11).
class AddSimulatedToNotifications < ActiveRecord::Migration[8.1]
  def change
    add_column :notifications, :simulated, :boolean, null: false, default: false
  end
end
