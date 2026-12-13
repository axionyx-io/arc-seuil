# frozen_string_literal: true

# Consignes de sécurité au kiosque (KIO-12) : texte par langue et vidéo courte du type de visiteur, montrés à chaque
# visite ou à la première seulement ; sur le passage, l'heure à laquelle le visiteur les a vues jusqu'au bout.
class AddSafetyBriefingToVisitorTypes < ActiveRecord::Migration[8.1]
  def change
    add_column :visitor_types, :safety_text_i18n, :json
    add_column :visitor_types, :safety_frequency, :string, limit: 16, null: false, default: "every"
    add_column :check_ins, :safety_viewed_at, :datetime
  end
end
