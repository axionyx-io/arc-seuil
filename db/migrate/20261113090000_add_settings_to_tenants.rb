# frozen_string_literal: true

# Réglages techniques d'une entité (plan du lot 4, vague 0) : surcharge de l'adaptateur par domaine
# ({"adapters" => {"sms" => "…"}}), que Seuil::Adapters.tenant_override lisait déjà sans que la colonne existe (la
# surcharge rendait toujours nil). Posée par la maintenance ou la console Cloud, jamais par un écran de l'entité.
class AddSettingsToTenants < ActiveRecord::Migration[8.1]
  def change
    add_column :tenants, :settings, :json
  end
end
