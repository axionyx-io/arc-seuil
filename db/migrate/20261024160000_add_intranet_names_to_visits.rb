# frozen_string_literal: true

# VIS-12 (contre-G5 PC2 lot 3) : la publication des noms est décidée à la création de la visite (option de l'entité
# active à ce moment, invitation qui en informe) et suit la série : ses occurrences générées plus tard et une série
# scindée gardent la décision d'origine, au lieu de dépendre de leur date de création.
class AddIntranetNamesToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :intranet_names, :boolean, null: false, default: false, after: :announcement_audience
  end
end
