# frozen_string_literal: true

# Enregistrement sans contact (KIO-14) : QR affiché par la tablette, parcours fait sur le téléphone du visiteur. Une
# session par QR : jeton (empreinte seule), téléphone lié à la première ouverture (empreinte d'un cookie posé sur ce
# téléphone), échéance courte, usage unique (used_at à l'arrivée enregistrée). Table technique liée au kiosque (comme
# kiosks), sans donnée personnelle.
class CreateKioskRemoteSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :kiosk_remote_sessions do |t|
      t.references :kiosk, null: false, foreign_key: true
      t.string :token_digest, null: false, limit: 64
      t.string :phone_digest, limit: 64
      t.datetime :expires_at, null: false
      t.datetime :opened_at
      t.datetime :used_at
      t.timestamps
    end
    add_index :kiosk_remote_sessions, :token_digest, unique: true
  end
end
