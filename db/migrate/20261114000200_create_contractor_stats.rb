# frozen_string_literal: true

# Heures de présence des intervenants par entreprise (STA-05, PLAN du lot 4 l.121) : agrégat quotidien par jour (fuseau
# du site), site, type « intervenant » et entreprise, AUCUN nom de personne ; l'entreprise y reste chiffrée comme sur
# le visiteur. Calculé chaque nuit et avant chaque purge, il survit à l'effacement des visites (RGPD-02).
class CreateContractorStats < ActiveRecord::Migration[8.1]
  def change
    create_table :contractor_stats do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :site, null: false, foreign_key: true
      t.date :day, null: false
      t.references :visitor_type, null: false, foreign_key: true
      t.text :company
      t.integer :stays, null: false, default: 0
      t.integer :people, null: false, default: 0
      t.integer :minutes, null: false, default: 0
      t.integer :open, null: false, default: 0
      t.timestamps
    end
    add_index :contractor_stats, %i[tenant_id day site_id]
  end
end
