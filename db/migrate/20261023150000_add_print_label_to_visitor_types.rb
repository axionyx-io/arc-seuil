# frozen_string_literal: true

# Étiquette visiteur (REC-07) : impression automatique à l'arrivée pour les types qui le prévoient.
class AddPrintLabelToVisitorTypes < ActiveRecord::Migration[8.1]
  def change
    add_column :visitor_types, :print_label, :boolean, null: false, default: false, after: :access_profile
  end
end
