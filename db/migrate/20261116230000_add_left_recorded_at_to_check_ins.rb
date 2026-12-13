# frozen_string_literal: true

# Heure à laquelle un départ a été ENREGISTRÉ (et non l'heure de départ déclarée, left_at, qui peut être antérieure :
# départ automatique à l'heure réglée, rattrapage). La liste d'urgence garde toute personne dont le départ a été
# enregistré après le début de l'évacuation (URG-01, audit du 16/11 : départ automatique rétro-daté en pleine évacuation).
class AddLeftRecordedAtToCheckIns < ActiveRecord::Migration[8.1]
  def change
    add_column :check_ins, :left_recorded_at, :datetime, precision: 6
  end
end
