# frozen_string_literal: true

# Modèle d'étiquette par type de visiteur (REC-10) : champs imprimés et leur ordre ; NULL = mise en page standard.
class AddLabelFieldsToVisitorTypes < ActiveRecord::Migration[8.1]
  def change
    add_column :visitor_types, :label_fields, :json
  end
end
