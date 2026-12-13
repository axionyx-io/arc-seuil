# frozen_string_literal: true

# Présences « qui est sur site » (§4.1) : tous les rôles, l'hôte pour ses seuls visiteurs, et l'assistant (NOT-05) pour
# ceux des hôtes qui lui délèguent (AuthContext#delegator_ids : assistant et hôte membres actuels de l'entité) ;
# arrivée/départ et badges depuis le poste d'accueil (REC-04/05) : admin et réception.
class CheckInPolicy < ApplicationPolicy
  def index? = any?(PRESENCE_READ_ALL, PRESENCE_READ_OWN)
  def show? = can?(PRESENCE_READ_ALL) || (can?(PRESENCE_READ_OWN) && own_visitor?)
  def create? = can?(BADGES_MANAGE)
  def update? = create?
  def badge? = can?(BADGES_MANAGE)
  def export? = any?(EXPORT_ALL, EXPORT_PRESENCE)

  class Scope < Scope
    def resolve
      return scope.all if can?(PRESENCE_READ_ALL)
      return scope.joins(:visit).where(visits: { host_user_id: [ user.id, *context.delegator_ids ] }) if can?(PRESENCE_READ_OWN)

      scope.none
    end
  end

  private

  # Délégants : seulement pour un passage de l'entité courante.
  def own_visitor?
    host_id = record.visit&.host_user_id
    host_id == user.id || (record.tenant_id == tenant&.id && context.delegator_ids.include?(host_id))
  end
end
