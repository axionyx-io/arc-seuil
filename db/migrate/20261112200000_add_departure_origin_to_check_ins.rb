# frozen_string_literal: true

# Origine d'un départ (REC-08, revue du 12/11, T3) : borne, accueil, lien ou départ automatique du soir. Le registre et
# le rapport à la réception distinguent ainsi un départ automatique d'un départ pointé par le visiteur.
class AddDepartureOriginToCheckIns < ActiveRecord::Migration[8.1]
  def change
    add_column :check_ins, :departure_origin, :string, limit: 16
  end
end
