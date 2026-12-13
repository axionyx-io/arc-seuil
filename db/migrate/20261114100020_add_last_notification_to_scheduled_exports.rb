# frozen_string_literal: true

# Exports programmés (STA-06, LOW de revue 35) : l'e-mail de la dernière période envoyée. Une remise définitivement
# échouée (failed, bounced) rend la période de nouveau due au passage suivant du job ; une notification purgée remet le
# lien à NULL (la période reste alors considérée comme partie). Trois envois au plus par période : une adresse qui
# rebondit n'est pas relancée chaque jour sans fin (revue 6252665).
class AddLastNotificationToScheduledExports < ActiveRecord::Migration[8.1]
  def change
    add_reference :scheduled_exports, :last_notification, foreign_key: { to_table: :notifications, on_delete: :nullify }
    add_column :scheduled_exports, :period_attempts, :integer, null: false, default: 0 # envois de la dernière période (3 au plus)
  end
end
