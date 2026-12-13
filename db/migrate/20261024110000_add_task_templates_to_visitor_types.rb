# frozen_string_literal: true

# VIS-11 : liste de tâches de l'intervenant (checklist sécurité, EPI requis) définie par type de visiteur, copiée dans
# la visite (table tasks) et confirmée par lien, au kiosque ou au poste d'accueil.
class AddTaskTemplatesToVisitorTypes < ActiveRecord::Migration[8.1]
  def change
    add_column :visitor_types, :task_templates, :json, after: :flow
  end
end
