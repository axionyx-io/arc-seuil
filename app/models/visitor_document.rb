# frozen_string_literal: true

# Document déposé par le visiteur avant sa visite (VIS-13) : assurance, certificat… un par demande du type de visiteur,
# fichier PDF, JPEG ou PNG de 5 Mo au plus, chiffré au repos ; vu par la réception et l'hôte de la visite (chaque
# téléchargement est journalisé), effacé avec la visite ou le visiteur (purge, RGPD-04).
class VisitorDocument < ApplicationRecord
  include TenantScoped
  include HasPublicId

  MAX_BYTES = 5.megabytes
  TYPES = %w[application/pdf image/jpeg image/png].freeze

  belongs_to :visit_visitor
  has_one_attached :file, dependent: :purge # effacement immédiat (purge, RGPD-04)

  validates :request_key, presence: true, uniqueness: { scope: :visit_visitor_id }
  validates :uploaded_at, presence: true
end
