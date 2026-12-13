# frozen_string_literal: true

# Point 2 de la fiche V2 : la borne n'écrit JAMAIS la fiche d'une personne déjà venue. Ce qu'elle corrige (civilité,
# prénom, nom, entreprise, fonction, e-mail, téléphone) devient UNE proposition par passage, à l'accueil : « Appliquer à
# la fiche » ou « Ignorer ». La ligne n'existe que tant qu'elle attend (appliquée ou ignorée : effacée ; sinon, purgée
# avec le passage). proposed_changes : JSON chiffré { champ => [avant, après] } (le nom « changes » est pris par Rails).
# kiosk_contact_created : le passage a été enregistré sur une fiche CRÉÉE par la borne (jeton retiré), seule fiche
# qu'« Appliquer » peut retirer, et seulement sans autre historique.
# visitors.possible_duplicate_of_id : fiche de la borne gardée parce qu'elle a un historique, marquée au carnet.
class CreateVisitorCorrections < ActiveRecord::Migration[8.1]
  def change
    create_table :visitor_corrections do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :visitor, null: false, foreign_key: { on_delete: :cascade }
      t.references :check_in, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.text :proposed_changes, null: false
      t.boolean :kiosk_contact_created, null: false, default: false
      t.timestamps
    end
    add_index :visitor_corrections, :public_id, unique: true
    add_reference :visitors, :possible_duplicate_of, foreign_key: { to_table: :visitors, on_delete: :nullify }
  end
end
