# frozen_string_literal: true

# Annonces intranet (INT-05, Q-L2-13) : visite cochée « à annoncer » et titre de l'annonce (aucun nom de personne),
# date de dernière publication ; case cochée par défaut selon le type de visiteur.
class AddIntranetAnnouncements < ActiveRecord::Migration[8.1]
  def change
    change_table :visits, bulk: true do |t|
      t.boolean :announce, null: false, default: false
      t.string :announcement_title, limit: 150
      t.datetime :intranet_published_at, precision: 6
      t.index %i[tenant_id announce scheduled_at]
    end
    add_column :visitor_types, :announce_default, :boolean, null: false, default: false, after: :print_label
  end
end
