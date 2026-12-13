# frozen_string_literal: true

# STA-05, décision d'Axionyx du 14/11 03h26 (en attendant Axionyx, PLAN l.196) : l'agrégat des heures des intervenants
# ne garde l'entreprise que si l'entité l'active (désactivé par défaut) ; alors chiffrée, même durée de conservation que
# les passages, effacée par RGPD-04. Désactivé, il ne garde que des totaux par jour, site et type d'intervenant.
class AddContractorCompanyStatsToTenants < ActiveRecord::Migration[8.1]
  def change
    add_column :tenants, :contractor_company_stats, :boolean, null: false, default: false
  end
end
