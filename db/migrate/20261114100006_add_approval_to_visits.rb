# frozen_string_literal: true

# Approbation d'une visite par un responsable avant l'envoi de l'invitation (VIS-16) : réglage par type de visiteur ;
# la visite attend (statut « pending_approval ») sans invitation ni passage possible au kiosque ; qui a décidé et quand.
class AddApprovalToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visitor_types, :requires_approval, :boolean, null: false, default: false
    change_table :visits, bulk: true do |t|
      t.references :approved_by, foreign_key: { to_table: :users }
      t.datetime :approval_decided_at
      t.string :invitation_locale, limit: 5
    end
  end
end
