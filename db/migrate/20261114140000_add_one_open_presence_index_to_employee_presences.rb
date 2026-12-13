# frozen_string_literal: true

# OPT-02 : une seule présence OUVERTE par entité, site et employé, garantie par la base
# (colonne générée + index unique, comme l'évacuation ouverte par site) ; deux arrivées simultanées ne font plus deux
# présences ouvertes (deux fois sur la liste d'urgence, un départ n'en fermait qu'une).
class AddOneOpenPresenceIndexToEmployeePresences < ActiveRecord::Migration[8.1]
  def up
    # Doublons déjà ouverts (course d'avant ce correctif) : seule la plus récente reste ouverte, chaque autre est close
    # à l'arrivée de la suivante (jamais une présence perdue de la liste d'urgence).
    execute <<~SQL.squish
      UPDATE employee_presences p JOIN employee_presences q
        ON q.tenant_id = p.tenant_id AND q.site_id = p.site_id AND q.user_id = p.user_id
       AND p.left_at IS NULL AND q.left_at IS NULL
       AND (q.arrived_at > p.arrived_at OR (q.arrived_at = p.arrived_at AND q.id > p.id))
      SET p.left_at = q.arrived_at
    SQL
    add_column :employee_presences, :open_user_id, :virtual, type: :bigint,
                                                            as: "(case when (`left_at` is null) then `user_id` end)", stored: true
    add_index :employee_presences, %i[tenant_id site_id open_user_id], unique: true, name: "index_employee_presences_one_open"
  end

  def down
    remove_index :employee_presences, name: "index_employee_presences_one_open"
    remove_column :employee_presences, :open_user_id
  end
end
