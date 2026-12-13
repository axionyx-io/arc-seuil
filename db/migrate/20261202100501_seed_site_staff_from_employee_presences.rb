# frozen_string_literal: true

# V2-1 — aucun trou à la mise à jour (contrôle du code du lot A, majeur 2, tranché par Axionyx) : le pointage quitte le
# kiosque et « Ma présence » est coupée par défaut ; sans reprise, un employé pointé disparaîtrait de la liste d'urgence à
# l'échéance de sa présence. Pour chaque site et chaque entité, chaque employé connu par le pointage (au moins une présence
# sur ce site, compte actif, encore membre de l'entité) devient un employé DÉCLARÉ de ce site (nom, service de l'annuaire,
# compte relié), une seule fois (rejouable). Juste après, la liste d'urgence est la même : l'employé encore pointé n'y est
# compté qu'une fois (CrossTenant::Emergency écarte la ligne déclarée d'un compte déjà présent par pointage).
# Descente : sans effet (les déclarations restent, retirées à l'écran si besoin).
class SeedSiteStaffFromEmployeePresences < ActiveRecord::Migration[8.1]
  # Modèles propres à la migration : indépendants des évolutions des modèles (portée d'entité, rappels).
  class MigrationPresence < ActiveRecord::Base
    self.table_name = "employee_presences"
  end

  def up
    copy_known_employees!
  end

  def down; end

  # Rend le nombre d'employés déclarés.
  def copy_known_employees!
    created = 0
    pairs = MigrationPresence.distinct.pluck(:tenant_id, :site_id, :user_id)
    pairs.group_by { |tenant_id, _, _| tenant_id }.each do |tenant_id, rows|
      tenant = Tenant.find(tenant_id)
      ActsAsTenant.with_tenant(tenant) do
        members = RoleAssignment.where(tenant_id: tenant_id).distinct.pluck(:user_id)
        rows.each do |_, site_id, user_id|
          user = User.find_by(id: user_id, active: true)
          next if user.nil? || members.exclude?(user_id)
          next if SiteStaff.exists?(site_id: site_id, user_id: user_id, deactivated_at: nil)

          SiteStaff.create!(site_id: site_id, user: user, name: user.name.presence || user.login, department: user.department.to_s.first(120).presence)
          created += 1
        end
      end
    end
    say "#{created} employé(s) connu(s) par le pointage déclaré(s) sur leur site"
    created
  end
end
