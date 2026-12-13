# frozen_string_literal: true

# V2-13 suite : une entité NOUVELLE démarre en mode « numéro de badge saisi par
# l'accueil » ; les entités EXISTANTES gardent la valeur posée par 20261202213003 (« exos », comportement d'avant). Seule
# la valeur par défaut de la colonne change : ALTER … SET DEFAULT ne réécrit aucune ligne. Réversible.
class NewTenantsBadgeNumberByDefault < ActiveRecord::Migration[8.1]
  def change
    change_column_default :tenants, :badge_mode, from: "exos", to: "number"
  end
end
