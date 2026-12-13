# frozen_string_literal: true

# Paramétrage de l'entité (sites, champs, règlements, rétention, e-mails) et statistiques : admin.
class TenantPolicy < ApplicationPolicy
  def show? = context.tenant == record
  def update? = show? && can?(SETTINGS_MANAGE)
  def settings? = update?
  def stats? = show? && can?(STATS_READ)
  def export? = show? && can?(EXPORT_ALL)
  # Synchronisation de l'annuaire (INT-01) : comptes et rôles, donc administrateur seulement.
  def directory_sync? = show? && can?(ROLES_MANAGE)
  # Droit d'accès et d'effacement d'une personne (RGPD-04) : privacy.manage (administrateur).
  def privacy? = show? && can?(PRIVACY_MANAGE)
end
