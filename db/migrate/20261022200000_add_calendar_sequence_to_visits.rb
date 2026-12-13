# frozen_string_literal: true

# Invitations de calendrier mises à jour (VIS-08, RFC 5545) : chaque modification ou annulation renvoie le même UID
# avec une SEQUENCE incrémentée, pour que l'agenda du visiteur remplace l'événement au lieu de le dupliquer.
class AddCalendarSequenceToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :calendar_sequence, :integer, null: false, default: 0, after: :cancelled_at
  end
end
