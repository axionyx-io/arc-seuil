# frozen_string_literal: true

# ADM-13 : textes des e-mails sortants par entité et par langue (objet, introduction, conclusion, pièces jointes
# facultatives de l'invitation). La mise en page, le QR, le .ics, les liens et les mentions obligatoires restent dans
# le code (Q-L3-6).
class CreateEmailTemplates < ActiveRecord::Migration[8.1]
  def change
    create_table :email_templates do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :template, limit: 64, null: false
      t.string :locale, limit: 5, null: false
      t.string :subject, limit: 150
      t.text :intro
      t.text :outro
      t.boolean :attach_plans, null: false, default: true
      t.boolean :attach_policies, null: false, default: true
      t.timestamps
    end
    add_index :email_templates, %i[tenant_id template locale], unique: true
  end
end
