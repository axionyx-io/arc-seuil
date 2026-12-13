# frozen_string_literal: true

# Image d'un contenu riche (ADR-0030 §4) : réencodée à l'envoi (ImageBudget, 2400 px au plus, métadonnées retirées),
# chiffrée au repos, référencée dans un SeuilDoc par `public_id` + `sha256` des octets réencodés. Jamais servie par une
# route publique : les rendus l'incluent (data:, cid:, octets du PDF). Une image n'est jamais réécrite ; la remplacer
# crée une autre ligne (l'empreinte d'un règlement signé reste vraie).
class RichTextAsset < ApplicationRecord
  include TenantScoped
  include HasPublicId

  TYPES = %w[image/png image/jpeg].freeze
  MAX_BYTES = 5.megabytes
  STORED_MAX_SIDE = 2400

  has_one_attached :image

  validates :filename, presence: true, length: { maximum: 120 }
  validates :content_type, inclusion: { in: TYPES }
  validates :sha256, format: { with: RichText::Schema::SHA256 }
  validates :byte_size, numericality: { greater_than: 0, less_than_or_equal_to: MAX_BYTES }

  def readonly?
    persisted?
  end

  # Résolveur pour les rendus (RichText::Renderer#assets) : images de l'entité courante seulement, empreinte vérifiée
  # par le rendu ; `cid` pour l'e-mail.
  def self.resolver
    cache = {}
    lambda do |public_id, sha256|
      cache.fetch([ public_id, sha256 ]) do
        asset = find_by(public_id: public_id, sha256: sha256)
        cache[[ public_id, sha256 ]] = asset && { content_type: asset.content_type, data: asset.image.download,
                                                  cid: "#{asset.public_id}@seuil" }
      end
    end
  end
end
