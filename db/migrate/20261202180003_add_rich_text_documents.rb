# frozen_string_literal: true

# V2 point 15 (ADR-0030) : contenu riche SeuilDoc à côté des colonnes d'origine, qui restent lisibles (retour arrière
# possible). Aucune donnée n'est réécrite ici : un texte sans document est converti À LA LECTURE depuis sa colonne
# d'origine (RichText::MarkdownImporter, sans perte) et prend sa colonne de document au premier enregistrement.
# Une version de règlement déjà signée garde `body_format = markdown` et son empreinte v1 pour toujours.
# Les textes logés dans des JSON existants (site_tenants.settings.texts, sites.entrances) prennent une clé sœur
# (texts_doc, waiting_area_doc_i18n) sans changement de structure.
class AddRichTextDocuments < ActiveRecord::Migration[8.1]
  def change
    add_column :policies, :body_format, :string, limit: 8, null: false, default: "markdown"
    add_column :policies, :body_doc_i18n, :json
    add_column :tenants, :privacy_doc, :json
    add_column :visitor_types, :safety_doc_i18n, :json
    add_column :email_templates, :body_doc, :json

    create_table :rich_text_assets do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false
      t.string :filename, limit: 120, null: false
      t.string :content_type, limit: 32, null: false
      t.integer :byte_size, null: false
      t.integer :width, null: false
      t.integer :height, null: false
      t.string :sha256, limit: 64, null: false
      t.timestamps
    end
    add_index :rich_text_assets, :public_id, unique: true
    add_index :rich_text_assets, [ :tenant_id, :sha256 ]
  end
end
