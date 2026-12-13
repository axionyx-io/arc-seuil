# frozen_string_literal: true

# SMS d'évacuation (URG-07, revue du 13/11) : liste des destinataires FIGÉE sous le verrou du site (un passage = une
# ligne, au plus un SMS), puis envoyée en job hors verrou. Chaque ligne suit son envoi (pending → sending → sent ou
# failed) : l'évacuation n'est « prévenue » que si toutes sont parties, et seules les lignes en échec se renvoient.
# Portée : l'entité du visiteur (son SMS, sa passerelle, son journal). Aucune donnée personnelle (identifiants seuls).
class CreateEvacuationSms < ActiveRecord::Migration[8.1]
  def change
    create_table :evacuation_sms do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :evacuation, null: false, foreign_key: true
      # Purge de conservation et effacement RGPD-04 (revue sécurité du 13/11) : supprimer un passage supprime ses lignes ;
      # supprimer une notification laisse la ligne sans elle.
      t.references :check_in, null: false, foreign_key: { on_delete: :cascade }
      t.references :notification, foreign_key: { on_delete: :nullify }
      t.string :status, null: false, limit: 16, default: "pending"
      t.timestamps
    end
    add_index :evacuation_sms, %i[evacuation_id check_in_id], unique: true
  end
end
