# frozen_string_literal: true

# Présence des employés (OPT-02) : QR personnel signé et révocable par collaborateur et par entité, pointages
# d'arrivée et de départ par site (kiosque ou back-office), et appel nominal d'une évacuation qui peut marquer un
# employé (roll_call_marks : un passage de visiteur OU une présence d'employé, jamais les deux).
class CreateEmployeePresences < ActiveRecord::Migration[8.1]
  def change
    create_table :employee_qr_codes do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :user, null: false, foreign_key: true
      t.datetime :issued_at, null: false
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :employee_qr_codes, :public_id, unique: true

    create_table :employee_presences do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :site, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.datetime :arrived_at, null: false
      t.datetime :left_at
      t.string :origin, null: false, limit: 16
      t.timestamps
    end
    add_index :employee_presences, :public_id, unique: true
    add_index :employee_presences, [ :site_id, :tenant_id, :arrived_at ]

    change_column_null :roll_call_marks, :check_in_id, true
    add_reference :roll_call_marks, :employee_presence, foreign_key: true
    add_index :roll_call_marks, [ :evacuation_id, :employee_presence_id ], unique: true
    add_check_constraint :roll_call_marks, "(check_in_id IS NULL) <> (employee_presence_id IS NULL)", name: "roll_call_marks_one_subject"
  end
end
