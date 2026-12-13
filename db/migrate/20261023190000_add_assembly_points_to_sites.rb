# frozen_string_literal: true

# Urgence (URG-01 à 04, Q-L2-8) : points de rassemblement du bâtiment (libellés FR/DE/EN, définis par l'administrateur
# de l'entité principale), recherche de l'évacuation en cours d'un site et unicité de l'évacuation ouverte.
class AddAssemblyPointsToSites < ActiveRecord::Migration[8.1]
  def change
    add_column :sites, :assembly_points, :json, after: :auto_checkout_at
    add_index :evacuations, %i[site_id ended_at]
    # Une seule évacuation ouverte par site, garantie par la base (pas seulement par le verrou applicatif) : colonne
    # générée = site tant que l'évacuation est en cours, NULL ensuite ; index unique (les NULL ne se heurtent pas).
    add_column :evacuations, :ongoing_site_id, :virtual, type: :bigint, as: "(case when `ended_at` is null then `site_id` end)", stored: true
    add_index :evacuations, :ongoing_site_id, unique: true
  end
end
