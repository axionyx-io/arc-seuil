# frozen_string_literal: true

# STA-01 à 03, RGPD-02 : agrégats quotidiens par jour (fuseau du site), site, type de visiteur et hôte, SANS aucune
# donnée de visiteur ; calculés chaque nuit et avant chaque purge, ils survivent à l'effacement des visites.
class CreateDailyStats < ActiveRecord::Migration[8.1]
  def change
    create_table :daily_stats do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :site, null: false, foreign_key: true
      t.date :day, null: false
      t.references :visitor_type, null: false, foreign_key: true
      t.references :host_user, null: false, foreign_key: { to_table: :users }
      t.integer :visits, null: false, default: 0
      t.integer :cancelled, null: false, default: 0
      t.integer :arrivals, null: false, default: 0
      t.integer :announced_arrivals, null: false, default: 0
      t.integer :kiosk_arrivals, null: false, default: 0
      t.integer :desk_arrivals, null: false, default: 0
      t.integer :policy_required, null: false, default: 0
      t.integer :policy_signed, null: false, default: 0
      t.timestamps
    end
    add_index :daily_stats, %i[tenant_id day site_id visitor_type_id host_user_id], unique: true, name: "index_daily_stats_unique"
  end
end
