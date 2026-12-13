# frozen_string_literal: true

# Pré-annonce depuis Outlook (INT-11, VIS-15) : invitation de réunion reçue sur la boîte dédiée, lue, puis gardée comme
# PROPOSITION que l'organisateur (un hôte connu) confirme, modifie ou écarte ; mises à jour et annulations suivies par
# l'UID iCalendar. Objet, lieu et participants chiffrés ; Message-ID gardé en empreinte seulement.
class CreateInboundInvitations < ActiveRecord::Migration[8.1]
  def change
    create_table :inbound_invitations do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :host_user, null: false, foreign_key: { to_table: :users }
      t.references :visit, foreign_key: true
      t.string :kind, null: false, limit: 16                # request | cancel
      t.string :status, null: false, limit: 16, default: "pending" # pending | confirmed | applied | dismissed | superseded
      t.string :ical_uid_digest, null: false, limit: 64
      t.integer :sequence, null: false, default: 0
      t.string :message_digest, null: false, limit: 64
      t.datetime :starts_at
      t.integer :duration_min
      t.text :subject
      t.text :location
      t.text :attendees
      t.boolean :sender_authenticated, null: false, default: false
      t.datetime :received_at, null: false
      t.datetime :decided_at
      t.timestamps
    end
    add_index :inbound_invitations, :public_id, unique: true
    add_index :inbound_invitations, %i[tenant_id message_digest], unique: true
    add_index :inbound_invitations, %i[tenant_id ical_uid_digest]
    add_index :inbound_invitations, %i[tenant_id host_user_id status]
  end
end
