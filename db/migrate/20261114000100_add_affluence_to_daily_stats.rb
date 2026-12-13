# frozen_string_literal: true

# Heures d'affluence et durée moyenne des visites (STA-04) : arrivées par heure du site (24 cases) et durées cumulées
# des visites terminées, toujours sans donnée personnelle. NULL = jour agrégé avant STA-04 (heures pas encore connues).
class AddAffluenceToDailyStats < ActiveRecord::Migration[8.1]
  def change
    add_column :daily_stats, :arrivals_by_hour, :json
    add_column :daily_stats, :stay_minutes, :integer, null: false, default: 0
    add_column :daily_stats, :stays, :integer, null: false, default: 0
  end
end
