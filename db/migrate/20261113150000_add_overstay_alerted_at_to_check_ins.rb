# frozen_string_literal: true

# Alerte à l'hôte quand son visiteur n'a pas pointé sa sortie à l'heure prévue (REC-09) : une seule fois par passage.
class AddOverstayAlertedAtToCheckIns < ActiveRecord::Migration[8.1]
  def change
    add_column :check_ins, :overstay_alerted_at, :datetime
  end
end
