# frozen_string_literal: true

# DN d'une correspondance groupe → rôle tel que saisi (casse d'origine), pour l'affichage seulement
# (28/11) : la clé de comparaison reste group_dn, en minuscules (synchronisation, unicité, anti-élévation). Vide pour
# une correspondance d'avant : l'affichage se replie sur group_dn.
class AddGroupDnDisplayToGroupRoleMappings < ActiveRecord::Migration[8.1]
  def change
    add_column :group_role_mappings, :group_dn_display, :string, limit: 255
  end
end
