# frozen_string_literal: true

# Colis reçus à l'accueil (OPT-01) : la permission du poste d'accueil (badges.manage : réception et administrateur),
# comme l'arrivée et le départ d'un visiteur au poste (REC-04, REC-05).
class ParcelPolicy < ApplicationPolicy
  def index? = can?(BADGES_MANAGE)
  def create? = index?
  def update? = index?
  def show? = index?

  class Scope < Scope
    def resolve
      can?(BADGES_MANAGE) ? scope.all : scope.none
    end
  end
end
