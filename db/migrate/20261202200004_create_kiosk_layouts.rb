# frozen_string_literal: true

# V2-17 (ADR-0031, part « appearance ») : BROUILLON de la mise en page de la tablette, un par entité et par site. Seule
# une version publiée (kiosk_releases) atteint la tablette. Document au schéma fermé (KioskLayoutDocument), sans URL,
# sans donnée personnelle ; verrou optimiste (deux éditeurs ouverts ne s'écrasent pas en silence).
class CreateKioskLayouts < ActiveRecord::Migration[8.1]
  def change
    create_table :kiosk_layouts do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :site, null: false, foreign_key: true
      t.json :document, null: false
      t.integer :lock_version, null: false, default: 0
      t.references :updated_by, foreign_key: { to_table: :users }
      t.timestamps
    end
    add_index :kiosk_layouts, :public_id, unique: true
    add_index :kiosk_layouts, %i[tenant_id site_id], unique: true
  end
end
