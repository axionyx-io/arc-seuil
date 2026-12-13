# frozen_string_literal: true

# V2 point 14 (ADR-0032) : la version figée du parcours suivie à l'arrivée. NULL pour les passages antérieurs et tant
# que le serveur ne sert pas encore le parcours publié (E4). Clé étrangère : une version figée ne s'efface jamais.
class AddJourneyVersionIdToCheckIns < ActiveRecord::Migration[8.1]
  def change
    add_reference :check_ins, :journey_version, foreign_key: true, null: true
  end
end
