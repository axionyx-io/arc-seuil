# frozen_string_literal: true

# Types de visiteurs avec leur parcours et leurs champs de formulaire (ADM-04, ADM-05, RGPD-05).
class CreateVisitorTypesAndFormFields < ActiveRecord::Migration[8.1]
  def change
    create_table :visitor_types do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false
      t.string :key, limit: 64, null: false
      t.json :name_i18n, null: false
      t.json :flow
      t.boolean :send_wifi, null: false, default: true
      t.boolean :send_policy, null: false, default: true
      t.boolean :requires_photo, null: false, default: false
      t.string :access_profile
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :visitor_types, :public_id, unique: true
    add_index :visitor_types, [ :tenant_id, :key ], unique: true

    create_table :form_fields do |t|
      t.references :tenant, null: false, foreign_key: true
      t.references :visitor_type, null: false, foreign_key: true
      t.string :key, limit: 64, null: false
      t.json :label_i18n, null: false
      t.string :kind, limit: 16, null: false
      t.json :options
      t.string :requirement, limit: 16, null: false, default: "optional"
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :form_fields, [ :visitor_type_id, :key ], unique: true
    add_index :form_fields, [ :tenant_id, :visitor_type_id ]
  end
end
