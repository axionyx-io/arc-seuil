# frozen_string_literal: true

# Plafonds anti-fraude des SMS (NOT-07, URG-07 ; G5 du 13/11, LOW-1 tranché) : crédit RÉSERVÉ de façon atomique, une
# ligne par jour et par portée (plateforme, entité), incrémentée par un UPDATE conditionnel (used < plafond) : en
# concurrence, le plafond n'est jamais dépassé. Table technique sans donnée personnelle ni colonne tenant_id
# (owner_id = 0 pour la plateforme, identifiant de l'entité sinon) : écrite et lue par SmsCredits seul.
class CreateSmsCredits < ActiveRecord::Migration[8.1]
  def change
    create_table :sms_credits do |t|
      t.string :scope, null: false, limit: 16
      t.bigint :owner_id, null: false, default: 0
      t.date :day, null: false
      t.integer :used, null: false, default: 0
      t.timestamps
    end
    add_index :sms_credits, %i[scope owner_id day], unique: true
  end
end
