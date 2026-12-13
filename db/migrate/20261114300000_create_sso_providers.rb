# frozen_string_literal: true

# Connexion unique par entité (INT-09, Microsoft Entra ID et tout fournisseur OIDC ou SAML 2.0 conforme) :
# - sso_providers : un fournisseur par entité, protocole « oidc » (émetteur, client, secret chiffré, métadonnées en
#   cache, R1 résilience) ou « saml » (entité, adresse SSO et certificat de signature du fournisseur d'identité) ;
# - sso_domains : domaines de connexion PROUVÉS (enregistrement DNS ou opérateur), uniques sur toute l'installation :
#   une entité ne peut jamais émettre des comptes dans le domaine d'une autre ;
# - sso_identities : lien (fournisseur, émetteur, sujet ou NameID) → utilisateur ; le sujet n'est stocké qu'en empreinte HMAC.
class CreateSsoProviders < ActiveRecord::Migration[8.1]
  def change
    create_table :sso_providers do |t|
      t.references :tenant, null: false, foreign_key: true, index: { unique: true }
      t.string :public_id, null: false, limit: 36
      t.string :protocol, null: false, limit: 8, default: "oidc"
      t.boolean :enabled, null: false, default: false
      t.string :issuer, limit: 500
      t.string :client_id, limit: 200
      t.text :client_secret
      t.string :saml_idp_entity_id, limit: 500
      t.string :saml_idp_sso_url, limit: 500
      t.text :saml_idp_certificate
      t.string :saml_groups_attribute, limit: 255
      t.string :saml_login_attribute, limit: 255
      t.string :groups_claim, null: false, limit: 40, default: "groups"
      t.json :discovery
      t.json :jwks
      t.datetime :metadata_fetched_at
      t.datetime :metadata_failed_at
      t.string :metadata_error, limit: 80
      t.timestamps
    end
    add_index :sso_providers, :public_id, unique: true

    create_table :sso_domains do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :sso_provider, null: false, foreign_key: true
      t.string :domain, null: false, limit: 253
      t.datetime :verified_at
      t.string :verified_by, limit: 16
      t.datetime :checked_at
      t.datetime :check_failed_since
      t.timestamps
    end
    add_index :sso_domains, :public_id, unique: true
    add_index :sso_domains, :domain, unique: true

    create_table :sso_identities do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :sso_provider, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :subject_digest, null: false, limit: 64
      t.datetime :last_login_at
      t.timestamps
    end
    add_index :sso_identities, :public_id, unique: true
    add_index :sso_identities, %i[sso_provider_id subject_digest], unique: true
  end
end
