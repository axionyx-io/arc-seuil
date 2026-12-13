# frozen_string_literal: true

require "rails_helper"
require_relative "dataset"

# Point 1 du plan §6 : toute table portant tenant_id est scopée par acts_as_tenant, sauf les tables
# techniques listées explicitement ici (avec leur justification). Une table ajoutée sans portée fait
# échouer cet exemple.
RSpec.describe "Isolation — couverture structurelle", :isolation do
  # Tables qui portent tenant_id sans être scopées : lues avant que l'entité soit connue.
  let(:global_tables_with_tenant_id) do
    {
      "roles" => "rôles intégrés avec tenant_id NULL, résolus avant le choix d'entité",
      "sessions" => "tenant_id = entité choisie pour la session, lue avant de poser le tenant",
      "site_tenants" => "rattachement site ↔ entité, lu par le kiosque avant le choix de l'entité",
      "audit_anchors" => "ancre des chaînes d'audit (tenant_id NULL = chaîne globale), écrite et lue par Seuil::Audit seul"
    }
  end

  # Tables SANS tenant_id (revue de sécurité, tri C4) : liste fermée, chacune avec sa raison. Une table métier
  # ajoutée sans tenant_id fait échouer la spec au lieu de passer sans portée.
  let(:tables_without_tenant_id) do
    {
      "tenants" => "les entités elles-mêmes (docs/developpement.md : tables sans tenant_id)",
      "sites" => "lieux physiques partagés entre entités par site_tenants (ADM-02)",
      "kiosks" => "appareil d'un site, servant toutes ses entités ; jeton d'appareil, entité choisie à chaque passage",
      "users" => "comptes de l'annuaire, rattachés aux entités par role_assignments",
      "kiosk_remote_sessions" => "session du téléphone d'un visiteur (KIO-14), rattachée à un kiosque (lui-même sans entité) ; " \
                                 "empreinte de jeton seule, aucune donnée personnelle ; l'entité est choisie à chaque passage",
      "sms_credits" => "compteur de crédit SMS par jour (portée plateforme ou entité par owner_id), sans donnée personnelle, " \
                       "lu et écrit par SmsCredits seul (NOT-07)",
      "active_storage_blobs" => "fichiers d'Active Storage ; l'accès passe par la pièce jointe d'un modèle scopé",
      "active_storage_attachments" => "lien pièce jointe ↔ enregistrement (polymorphe), servi par le contrôleur du modèle scopé",
      "active_storage_variant_records" => "variantes d'un blob, même accès que le blob",
      "schema_migrations" => "table technique de Rails",
      "ar_internal_metadata" => "table technique de Rails"
    }
  end

  let(:tables_without) do
    sql = Rails.root.join("db/structure.sql").read
    sql.scan(/CREATE TABLE `([^`]+)` \((.*?)\n\)/m).reject { |_, body| body.include?("`tenant_id`") }.map(&:first)
  end

  let(:models_by_table) do
    Rails.application.eager_load!
    ApplicationRecord.descendants.reject(&:abstract_class?).index_by(&:table_name)
  end
  let(:tables_with_tenant_id) do
    sql = Rails.root.join("db/structure.sql").read
    sql.scan(/CREATE TABLE `([^`]+)` \((.*?)\n\)/m).select { |_, body| body.include?("`tenant_id`") }.map(&:first)
  end

  it "justifie chaque table sans tenant_id (liste fermée), sans entrée périmée" do
    expect(tables_without - tables_without_tenant_id.keys).to eq([]),
      "tables sans tenant_id ni justification : #{(tables_without - tables_without_tenant_id.keys).join(", ")}"
    expect(tables_without_tenant_id.keys - tables_without).to eq([])
  end



  it "scope par entité chaque table portant tenant_id (hors liste blanche justifiée)" do
    expect(tables_with_tenant_id).to include("role_assignments", "api_tokens")
    unscoped = tables_with_tenant_id.reject do |table|
      global_tables_with_tenant_id.key?(table) || models_by_table[table]&.include?(TenantScoped)
    end
    expect(unscoped).to eq([]), "tables avec tenant_id sans TenantScoped : #{unscoped.join(", ")}"
  end

  it "n'a pas de liste blanche périmée ni de modèle scopé sans tenant_id" do
    stale = global_tables_with_tenant_id.keys - tables_with_tenant_id
    expect(stale).to eq([])
    IsolationDataset.scoped_models.each do |model|
      expect(model.column_names).to include("tenant_id"), "#{model.name} est scopé sans colonne tenant_id"
      expect(model).to include(TenantScoped), "#{model.name} utilise acts_as_tenant sans le concern TenantScoped"
    end
  end

  it "possède un constructeur de jeu de données pour chaque modèle scopé" do
    missing = IsolationDataset.scoped_models.reject { |m| IsolationDataset.builder_for(m) }
    expect(missing).to eq([]), "ajoutez IsolationDataset.register pour : #{missing.map(&:name).join(", ")}"
  end
end
