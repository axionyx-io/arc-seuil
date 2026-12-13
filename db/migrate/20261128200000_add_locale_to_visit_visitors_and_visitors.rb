# frozen_string_literal: true

# ADM-13 (contrôle qualité du 28/11, Axionyx 20h19) : langue du visiteur gardée sur sa participation (suivie par tous
# les envois de cette visite) et sur le contact du carnet (proposée par défaut à la visite suivante).
class AddLocaleToVisitVisitorsAndVisitors < ActiveRecord::Migration[8.1]
  def change
    add_column :visit_visitors, :locale, :string, limit: 5
    add_column :visitors, :locale, :string, limit: 5
  end
end
