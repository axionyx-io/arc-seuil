# frozen_string_literal: true

# Absents par jour (REC-01, STA-01) : compteur ajouté aux agrégats quotidiens (revue du 12/11, T6).
class AddNoShowsToDailyStats < ActiveRecord::Migration[8.1]
  def change
    add_column :daily_stats, :no_shows, :integer, null: false, default: 0
  end
end
