# frozen_string_literal: true

# Exports programmés envoyés par e-mail (STA-06) : programmation hebdomadaire ou mensuelle par un administrateur des
# statistiques ; à chaque échéance, un LIEN signé (empreinte seule en base, 7 jours, 3 téléchargements) part par e-mail,
# jamais le fichier (NOT-04, SECU-09).
class CreateScheduledExports < ActiveRecord::Migration[8.1]
  def change
    create_table :scheduled_exports do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :user, null: false, foreign_key: true
      t.references :site, foreign_key: true
      t.string :frequency, null: false, limit: 16
      t.datetime :last_run_at
      t.date :last_period_to # fin de la dernière période envoyée : une période n'est jamais envoyée deux fois
      t.timestamps
    end
    add_index :scheduled_exports, :public_id, unique: true

    create_table :export_links do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :scheduled_export, null: false, foreign_key: { on_delete: :cascade }
      t.string :token_digest, null: false, limit: 64
      t.date :period_from, null: false
      t.date :period_to, null: false
      t.integer :uses_left, null: false, default: 3
      t.datetime :expires_at, null: false
      t.timestamps
    end
    add_index :export_links, :token_digest, unique: true
  end
end
