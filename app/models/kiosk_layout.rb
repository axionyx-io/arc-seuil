# frozen_string_literal: true

# Brouillon de la mise en page de la tablette (V2-17, part « appearance » d'ADR-0031) : un par entité et par site.
# Enregistrer n'écrit qu'ici ; la tablette ne voit que la version publiée (KioskRelease). Le document est validé par
# KioskLayoutDocument (schéma fermé, garde-fous) à chaque enregistrement.
class KioskLayout < ApplicationRecord
  include TenantScoped
  include HasPublicId

  belongs_to :site
  belongs_to :updated_by, class_name: "User", optional: true

  validates :site_id, uniqueness: { scope: :tenant_id }
  validate :document_is_valid

  before_validation :sync_texts_from_docs, :normalize_document

  # Brouillon de cette entité sur ce site ; à défaut, construit depuis le thème actuel (aucune perte, non enregistré).
  def self.draft_for(site_tenant)
    find_by(site: site_tenant.site) || new(site: site_tenant.site, document: KioskLayoutDocument.from_theme(site_tenant))
  end

  def problems
    KioskLayoutDocument.new(document).problems
  end

  # Revue g1 (235a6e23) : des variantes choisies à la main pour une couleur de marque ne valent plus pour une autre ; la
  # couleur change → elles sont effacées du brouillon (la variante calculée reprend). Écriture du BROUILLON seulement,
  # sans toucher au verrou optimiste (un enregistrement en cours de l'éditeur reste valable).
  VARIANT_KEYS = %w[primary_light primary_dark].freeze

  def self.clear_variants!(site_tenant)
    ActsAsTenant.with_tenant(site_tenant.tenant) do
      layout = find_by(site: site_tenant.site)
      theme = layout&.document&.dig("theme")
      next unless theme.is_a?(Hash) && VARIANT_KEYS.any? { |key| theme[key] }

      document = layout.document.merge("theme" => theme.except(*VARIANT_KEYS))
      layout.update_columns(document: KioskLayoutDocument.normalize(document), updated_at: Time.current)
    end
  end

  private

  # Bloc « Texte » riche (V2 point 15) : le texte brut suit le document, avec le nom de l'entité et du site.
  def sync_texts_from_docs
    return unless document.is_a?(Hash)

    values = { "tenant.name" => (tenant || ActsAsTenant.current_tenant)&.name, "site.name" => site&.name }
    self.document = KioskLayoutDocument.with_texts_from_docs(document.deep_stringify_keys, values)
  end

  def normalize_document
    self.document = KioskLayoutDocument.normalize(document) if document.is_a?(Hash)
  end

  def document_is_valid
    KioskLayoutDocument.new(document).problems.each { |problem| errors.add(:document, problem) }
  end
end
