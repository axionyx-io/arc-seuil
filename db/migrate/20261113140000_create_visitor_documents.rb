# frozen_string_literal: true

# Questionnaire de pré-visite et dépôt de documents (VIS-13) : réglés par type de visiteur ; réponses chiffrées sur la
# participation ; un document déposé par demande (assurance, certificat…), fichier chiffré de 5 Mo au plus.
class CreateVisitorDocuments < ActiveRecord::Migration[8.1]
  def change
    add_column :visitor_types, :questionnaire, :boolean, null: false, default: false
    add_column :visitor_types, :document_requests, :json
    add_column :visit_visitors, :questionnaire_data, :text
    add_column :visit_visitors, :questionnaire_at, :datetime

    create_table :visitor_documents do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :visit_visitor, null: false, foreign_key: true
      t.string :request_key, null: false, limit: 64
      t.datetime :uploaded_at, null: false
      t.timestamps
    end
    add_index :visitor_documents, :public_id, unique: true
    add_index :visitor_documents, %i[visit_visitor_id request_key], unique: true
  end
end
