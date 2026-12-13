# frozen_string_literal: true

# Employé DÉCLARÉ sur un site par le back-office (V2-1, Axionyx 02/12 ; décisions Q1 et E1 d'Axionyx) : source de la liste
# d'urgence indépendante de tout pointage. Une personne active d'un site figure sur la liste d'urgence et à l'appel
# nominal de ce site (kind « staff »), comptée au PDF et au rapport d'évacuation. Nom chiffré (SECU-01) ; service en
# clair (un intitulé d'équipe, pas une donnée personnelle) ; compte du back-office facultatif (même entité). Déclarée,
# modifiée ou retirée à l'écran « Employés déclarés » ou par import CSV/XLSX (SiteStaffImport), journalisé sans le nom.
# Le retrait est DOUX (`deactivated_at`) : marques d'appel et rapports d'évacuation passés gardent la personne (URG-06,
# contrôle du code du lot A, majeur 1) ; une personne retirée ne figure plus nulle part ailleurs.
class SiteStaff < ApplicationRecord
  self.table_name = "site_staff"

  include TenantScoped
  include HasPublicId

  NAME_MAX = 120

  encrypts :name

  belongs_to :site
  belongs_to :user, optional: true
  has_many :roll_call_marks, dependent: :restrict_with_exception # jamais supprimé : retrait doux (deactivated_at)
  has_many :evacuation_staff, class_name: "EvacuationStaff", dependent: :restrict_with_exception

  validates :name, presence: true, length: { maximum: NAME_MAX }, format: { without: /[\r\n]/ }
  validates :department, length: { maximum: NAME_MAX }, format: { without: /[\r\n]/ }, allow_blank: true
  validate :site_served_by_tenant
  validate :user_member_of_tenant

  normalizes :name, :department, with: ->(value) { value.to_s.squish.presence }

  # Encore déclarés (non retirés) ; « active » : sur la liste d'urgence (non désactivés).
  scope :current, -> { where(deactivated_at: nil) }
  scope :active, -> { current.where(active: true) }

  # Même personne sur le même site (import, doublon de saisie) : nom identique, casse et espaces ignorés.
  def self.key(name) = name.to_s.squish.unicode_normalize(:nfkc).downcase

  private

  def site_served_by_tenant
    errors.add(:site, :invalid) if site && tenant && !site.served_by?(tenant)
  end

  def user_member_of_tenant
    errors.add(:user, :invalid) if user && tenant && !RoleAssignment.exists?(tenant_id: tenant_id, user_id: user_id)
  end
end
