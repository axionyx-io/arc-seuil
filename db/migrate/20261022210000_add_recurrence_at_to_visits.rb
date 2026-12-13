# frozen_string_literal: true

# Créneau d'origine d'une occurrence de série (VIS-06/VIS-08, relecture b19) : il ne change pas quand l'occurrence est
# déplacée. La génération (VisitRecurrence.extend!) ne recrée donc jamais un créneau libéré par un déplacement, et
# l'invitation de calendrier désigne l'occurrence par ce créneau (RECURRENCE-ID).
class AddRecurrenceAtToVisits < ActiveRecord::Migration[8.1]
  def up
    add_column :visits, :recurrence_at, :datetime, precision: 6, after: :recurrence_parent_id
    execute "UPDATE visits SET recurrence_at = scheduled_at WHERE recurrence_parent_id IS NOT NULL"
  end

  def down
    remove_column :visits, :recurrence_at
  end
end
