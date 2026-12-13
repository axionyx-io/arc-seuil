# frozen_string_literal: true

# La visite, objet central (CDC §9) : relie visiteurs, hôte, site, type et entité (VIS-01…VIS-09).
class CreateVisits < ActiveRecord::Migration[8.1]
  def change
    create_table :visits do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false
      t.references :site, null: false, foreign_key: true
      t.references :host_user, null: false, foreign_key: { to_table: :users }
      t.references :visitor_type, null: false, foreign_key: true
      t.datetime :scheduled_at, null: false
      t.integer :duration_min, null: false, default: 60
      t.text :purpose
      t.string :status, limit: 16, null: false, default: "expected"
      t.json :recurrence
      t.references :recurrence_parent, foreign_key: { to_table: :visits }
      t.integer :participants_count, null: false, default: 1
      t.references :created_by, foreign_key: { to_table: :users }
      t.datetime :cancelled_at
      t.timestamps
    end
    add_index :visits, :public_id, unique: true
    add_index :visits, [ :tenant_id, :scheduled_at ]
    add_index :visits, [ :tenant_id, :status ]
    add_index :visits, [ :site_id, :scheduled_at ]

    create_table :visit_visitors do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :visit, null: false, foreign_key: true
      t.references :visitor, null: false, foreign_key: true
      t.string :status, limit: 16, null: false, default: "expected"
      t.timestamps
    end
    add_index :visit_visitors, [ :visit_id, :visitor_id ], unique: true
  end
end
