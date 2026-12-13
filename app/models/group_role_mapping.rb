# frozen_string_literal: true

# Groupe d'annuaire (DN) qui confère un rôle dans une entité (ADM-09, INT-01).
class GroupRoleMapping < ApplicationRecord
  include TenantScoped
  include HasPublicId

  belongs_to :role

  normalizes :group_dn, with: ->(dn) { dn.to_s.strip.downcase }

  # Casse d'origine, pour l'affichage seulement : group_dn reste la clé, en minuscules.
  def group_dn=(value)
    self.group_dn_display = value.to_s.strip.presence&.first(255)
    super
  end

  def display_dn = group_dn_display.presence && group_dn_display.downcase == group_dn ? group_dn_display : group_dn

  # Groupes DÉJÀ CONNUS de l'entité courante (décision d'Axionyx du 28/11 12h33, option b) : ses correspondances et les
  # groupes de ses attributions, sous sa portée (TenantScoped) ; jamais une lecture de l'annuaire. DN d'affichage, un par
  # clé en minuscules, triés.
  def self.known_dns
    mapped = all.to_a.index_by(&:group_dn).transform_values(&:display_dn)
    assigned = RoleAssignment.where(source: RoleAssignment::GROUP_SOURCES).where.not(ad_group_dn: [ nil, "" ]).distinct.pluck(:ad_group_dn)
    assigned.each { |dn| mapped[dn.to_s.downcase] ||= dn }
    mapped.values.uniq.sort_by(&:downcase)
  end

  validates :group_dn, presence: true, uniqueness: { scope: [ :tenant_id, :role_id ] }
  validate { errors.add(:role, :invalid) if role && !role.built_in? && role.tenant_id != tenant_id }
end
