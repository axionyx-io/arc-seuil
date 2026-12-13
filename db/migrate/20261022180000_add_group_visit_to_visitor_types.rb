# frozen_string_literal: true

# Visite de groupe (KIO-10) : un responsable s'enregistre et indique le nombre de participants (visits
# .participants_count) ; le type le déclare explicitement, l'administrateur pouvant créer ses propres types.
class AddGroupVisitToVisitorTypes < ActiveRecord::Migration[8.1]
  def up
    add_column :visitor_types, :group_visit, :boolean, null: false, default: false, after: :requires_photo
    execute "UPDATE visitor_types SET group_visit = TRUE WHERE `key` = 'group'"
  end

  def down
    remove_column :visitor_types, :group_visit
  end
end
