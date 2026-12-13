# frozen_string_literal: true

# Rôle = ensemble de permissions fines (Seuil::Permissions). Quatre rôles intégrés (tenant_id NULL) ;
# un rôle personnalisé appartient à une entité (ADM-09, v1.x). Matrice des droits : CDC §4.1.
class Role < ApplicationRecord
  BUILT_IN = %w[admin reception security host].freeze

  belongs_to :tenant, optional: true
  has_many :role_assignments, dependent: :restrict_with_error

  validates :key, presence: true, format: { with: /\A[a-z][a-z0-9_]{1,63}\z/ }, uniqueness: { scope: :tenant_id }
  validates :name_i18n, presence: true
  validate :permissions_known

  scope :built_in, -> { where(tenant_id: nil) }

  def built_in?
    tenant_id.nil?
  end

  def permission?(permission)
    permissions.include?(permission.to_s)
  end

  def name(locale = I18n.locale)
    name_i18n[locale.to_s] || name_i18n[I18n.default_locale.to_s] || key
  end

  private

  def permissions_known
    unknown = Array(permissions) - Seuil::Permissions::ALL
    errors.add(:permissions, "inconnues : #{unknown.join(", ")}") if unknown.any?
  end
end
