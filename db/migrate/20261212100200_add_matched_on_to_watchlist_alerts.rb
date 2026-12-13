# frozen_string_literal: true

# Point 2 de la fiche V2 (B1/B2) : à l'arrivée d'une personne déjà venue, la liste de surveillance compare la FICHE du
# contact (jeton présenté, gardé ou retiré) ET ce qui a été DÉCLARÉ à la borne (nom tapé, entreprise du passage).
# L'alerte dit laquelle a correspondu : « card » (fiche) ou « declared » (déclarée) ; NULL avant ce lot.
class AddMatchedOnToWatchlistAlerts < ActiveRecord::Migration[8.1]
  def change
    add_column :watchlist_alerts, :matched_on, :string, limit: 16
  end
end
