# frozen_string_literal: true

# Personne marquée « en sécurité » lors d'un appel nominal, par point de rassemblement (URG-03) : un visiteur (passage),
# un employé pointé (présence, OPT-02) ou un employé déclaré sur le site (V2-1, SiteStaff) ; toujours UNE seule de ces
# trois personnes (contrainte de la base).
class RollCallMark < ApplicationRecord
  include TenantScoped

  SUBJECTS = %i[check_in employee_presence site_staff].freeze

  belongs_to :evacuation
  belongs_to :check_in, optional: true
  belongs_to :employee_presence, optional: true
  belongs_to :site_staff, optional: true
  belongs_to :marked_by, class_name: "User", optional: true

  validates :marked_safe_at, presence: true
  validates :check_in_id, uniqueness: { scope: :evacuation_id }, allow_nil: true
  validates :employee_presence_id, uniqueness: { scope: :evacuation_id }, allow_nil: true
  validates :site_staff_id, uniqueness: { scope: :evacuation_id }, allow_nil: true
  validate { errors.add(:base, :invalid) unless SUBJECTS.count { |s| self[:"#{s}_id"] } == 1 }

  # Personne marquée (passage, présence ou employé déclaré).
  def subject = check_in || employee_presence || site_staff

  # L'évacuation couvre toutes les entités du site (Q-L2-2) : la marque appartient à l'entité de l'évacuation, la
  # personne marquée peut être celle d'une autre entité DU MÊME SITE. Seule exception au contrôle d'entité des
  # associations, vérifiée par CrossTenant::Emergency.mark! (même site, liste de cette évacuation) ; relecture humaine.
  def validate_tenant_association?(association)
    SUBJECTS.exclude?(association.name) && super
  end
end
