# frozen_string_literal: true

# Point 2 de la fiche V2 (« Je suis déjà venu·e » : la fiche du contact) : la FONCTION de la personne.
# - `visitors.job_title` : texte chiffré (`encrypts`, comme l'entreprise), vide par défaut.
# - Champ standard « job_title » ajouté à chaque type de visiteur existant, MASQUÉ (aucun formulaire d'une entité
#   existante ne change ; l'administrateur l'active, ADM-05), en dernière position.
# Réversible : la descente retire les champs « job_title » des types, puis la colonne.
class AddJobTitleToVisitors < ActiveRecord::Migration[8.1]
  # Modèle propre à la migration : indépendant des évolutions du modèle (portée d'entité, rappels).
  class MigrationFormField < ActiveRecord::Base
    self.table_name = "form_fields"
  end

  JOB_TITLE_FIELD = { kind: "text", requirement: "hidden",
                      label_i18n: { "fr" => "Fonction", "de" => "Funktion", "en" => "Job title" } }.freeze

  def up
    add_column :visitors, :job_title, :text
    add_job_title_fields!
  end

  def down
    MigrationFormField.where(key: "job_title").delete_all
    remove_column :visitors, :job_title
  end

  # Chaque type existant reçoit le champ, masqué, après ses champs actuels.
  def add_job_title_fields!
    MigrationFormField.reset_column_information
    now = Time.current
    select_rows("SELECT id, tenant_id FROM visitor_types").each do |type_id, tenant_id|
      next if MigrationFormField.exists?(visitor_type_id: type_id, key: "job_title")

      position = MigrationFormField.where(visitor_type_id: type_id).maximum(:position).to_i + 1
      MigrationFormField.create!(JOB_TITLE_FIELD.merge(tenant_id: tenant_id, visitor_type_id: type_id, key: "job_title",
                                                       position: position, created_at: now, updated_at: now))
    end
  end
end
