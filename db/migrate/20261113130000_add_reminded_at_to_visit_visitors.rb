# frozen_string_literal: true

# Rappel au visiteur la veille de sa visite (VIS-14) : heure d'envoi, une fois par participation ; remise à vide si la
# visite change de date.
class AddRemindedAtToVisitVisitors < ActiveRecord::Migration[8.1]
  def change
    add_column :visit_visitors, :reminded_at, :datetime
  end
end
