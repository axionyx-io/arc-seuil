# frozen_string_literal: true

# Préférences de notification par utilisateur et par entité (NOT-05) : canaux de l'avis d'arrivée (e-mail, Teams) et
# délégation à un assistant (un collaborateur de l'entité qui reçoit les avis et prépare les visites de l'hôte).
class CreateNotificationPreferences < ActiveRecord::Migration[8.1]
  def change
    create_table :notification_preferences do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.boolean :email, null: false, default: true
      t.boolean :teams, null: false, default: false
      t.references :delegate_user, foreign_key: { to_table: :users }
      t.datetime :delegated_at
      t.timestamps
    end
    add_index :notification_preferences, %i[tenant_id user_id], unique: true
  end
end
