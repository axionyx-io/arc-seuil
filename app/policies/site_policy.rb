# frozen_string_literal: true

# Sites de l'entité (ADM-02, ADM-03) : paramétrage par l'administrateur. Les réglages propres à l'entité
# (site_tenants.settings) sont modifiables par chaque entité du site ; les champs du bâtiment (nom, adresse,
# fuseau, plans) seulement par l'entité principale ou unique occupante (Site#managed_by?).
class SitePolicy < ApplicationPolicy
  def index? = can?(SETTINGS_MANAGE)
  def create? = index?
  def show? = index? && record.is_a?(Site) && record.served_by?(tenant)
  def update? = show?
  def manage_site? = show? && record.managed_by?(tenant)
  # Partage de la liste de surveillance (SEC-04, décision d'Axionyx du 16/11 19h21) : réglages du site ET gestion de la
  # liste ; un rôle « réglages » sans watchlist.manage ne peut pas exposer la liste aux entités voisines.
  def share_watchlist? = update? && can?(WATCHLIST_MANAGE)
  def destroy? = manage_site? && !record.shared?
  def plan? = show?

  class Scope < Scope
    def resolve
      return scope.none unless can?(SETTINGS_MANAGE)

      scope.where(id: SiteTenant.where(tenant_id: context.tenant.id).select(:site_id))
    end
  end
end
