# frozen_string_literal: true

# G5 PC2 lot 3 :
# - VIS-11 : la liste de tâches est confirmée par chaque visiteur (tâche, visiteur), plus par la visite entière ;
# - VIS-12 : date d'activation de l'option « noms des visiteurs » ; seules les visites créées après elle publient des
#   noms (leurs invitations portent l'information).
class AddVisitorToTasksAndNamesSince < ActiveRecord::Migration[8.1]
  def change
    add_reference :tasks, :visitor, foreign_key: { on_delete: :cascade }, after: :visit_id
    add_column :tenants, :intranet_visitor_names_since, :datetime, after: :intranet_visitor_names
  end
end
