# frozen_string_literal: true

# V2-1 (Axionyx 02/12, décisions Q1 et E1 d'Axionyx) : le pointage des employés quitte le kiosque.
# - `tenants.employee_presence_enabled` : paramètre d'ENTITÉ de « Ma présence » (pointage au back-office), coupé par
#   défaut, y compris pour les entités existantes ; les présences déjà pointées restent en base.
# - `site_staff` : employés DÉCLARÉS sur un site par le back-office (liste, import CSV/XLSX), source de la liste
#   d'urgence indépendante du pointage ; nom chiffré, service, actif, compte du back-office facultatif ; retrait DOUX
#   (`deactivated_at`) : une marque d'appel ou un rapport d'évacuation passé ne perd jamais la personne (URG-06).
# - `evacuation_staff` : photo, au début de chaque évacuation (et pour qui est déclaré pendant), des employés déclarés
#   de la liste (nom chiffré, service) : l'appel nominal terminé, le rapport et son PDF restent figés (URG-06).
# - `roll_call_marks.site_staff_id` : un appel nominal peut marquer un employé déclaré ; une marque désigne toujours
#   UNE seule personne (passage, présence pointée ou employé déclaré).
# Descente : les marques d'appel d'employés déclarés sont effacées (l'ancienne contrainte ne connaît que deux sujets).
class CreateSiteStaff < ActiveRecord::Migration[8.1]
  def change
    add_column :tenants, :employee_presence_enabled, :boolean, null: false, default: false

    create_table :site_staff do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :site, null: false, foreign_key: true
      t.references :user, foreign_key: true
      t.text :name, null: false
      t.string :department, limit: 120
      t.boolean :active, null: false, default: true
      t.datetime :deactivated_at
      t.timestamps
    end
    add_index :site_staff, :public_id, unique: true
    add_index :site_staff, %i[site_id tenant_id active]

    create_table :evacuation_staff do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :evacuation, null: false, foreign_key: true
      t.references :site_staff, null: false, foreign_key: { to_table: :site_staff }
      t.text :name, null: false
      t.string :department, limit: 120
      t.timestamps
    end
    add_index :evacuation_staff, %i[evacuation_id site_staff_id], unique: true

    add_reference :roll_call_marks, :site_staff, foreign_key: { to_table: :site_staff }
    add_index :roll_call_marks, %i[evacuation_id site_staff_id], unique: true
    reversible do |dir|
      dir.up do
        remove_check_constraint :roll_call_marks, name: "roll_call_marks_one_subject"
        add_check_constraint :roll_call_marks,
                             "((check_in_id IS NOT NULL) + (employee_presence_id IS NOT NULL) + (site_staff_id IS NOT NULL)) = 1",
                             name: "roll_call_marks_one_subject"
      end
      dir.down do
        remove_check_constraint :roll_call_marks, name: "roll_call_marks_one_subject"
        add_check_constraint :roll_call_marks, "(check_in_id IS NULL) <> (employee_presence_id IS NULL)", name: "roll_call_marks_one_subject"
      end
    end
    # À la descente, AVANT le retour à l'ancienne contrainte (les étapes se déroulent à l'envers).
    reversible { |dir| dir.down { execute "DELETE FROM roll_call_marks WHERE site_staff_id IS NOT NULL" } }
  end
end
