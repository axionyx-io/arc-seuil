# frozen_string_literal: true

# V2-13 (Axionyx 02/12, décision A9 : « Exhaust » = Exos) : réglage d'entité « Badges » à trois valeurs (none : aucun badge ;
# number : numéro de badge saisi par l'accueil ; exos : badge émis par le contrôle d'accès Exos, comportement d'avant,
# valeur des entités existantes) et numéro saisi sur le passage (40 caractères au plus, recherche des doublons parmi les
# présents d'un site). Réversible.
class AddBadgeModeAndBadgeNumber < ActiveRecord::Migration[8.1]
  def change
    add_column :tenants, :badge_mode, :string, limit: 16, null: false, default: "exos"
    add_column :check_ins, :badge_number, :string, limit: 40
    add_index :check_ins, %i[site_id badge_number]
  end
end
