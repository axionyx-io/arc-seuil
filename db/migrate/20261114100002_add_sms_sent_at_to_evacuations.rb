# frozen_string_literal: true

# SMS d'évacuation aux visiteurs présents (URG-07) : envoyé une seule fois par évacuation, horodaté ; nombre de SMS mis
# en file (sans numéro ni nom).
class AddSmsSentAtToEvacuations < ActiveRecord::Migration[8.1]
  def change
    add_column :evacuations, :sms_sent_at, :datetime, precision: 6
    add_column :evacuations, :sms_count, :integer
  end
end
