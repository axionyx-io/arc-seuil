# frozen_string_literal: true

# Colis reçus à l'accueil (OPT-01) : destinataire (collaborateur de l'entité), transporteur, référence d'envoi chiffrée,
# photo de l'étiquette en option, avis et relances au destinataire, remise signée (empreinte de la signature figée) ou
# retour au transporteur. Données propres à l'entité, purgées selon la règle de conservation « parcels ».
class CreateParcels < ActiveRecord::Migration[8.1]
  def change
    create_table :parcels do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :site, null: false, foreign_key: true
      t.references :recipient_user, null: false, foreign_key: { to_table: :users }
      t.string :carrier, null: false, limit: 60
      t.text :reference
      t.string :status, null: false, limit: 16, default: "awaiting"
      t.datetime :received_at, null: false
      t.references :received_by, foreign_key: { to_table: :users }
      t.datetime :notified_at
      t.integer :reminders_count, null: false, default: 0
      t.datetime :last_reminded_at
      t.datetime :closed_at
      t.references :closed_by, foreign_key: { to_table: :users }
      t.text :collector_name
      t.string :signature_sha256, limit: 64
      t.timestamps
    end
    add_index :parcels, :public_id, unique: true
    add_index :parcels, [ :tenant_id, :status, :site_id ]
  end
end
