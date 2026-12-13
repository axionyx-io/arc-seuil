# frozen_string_literal: true

# Alertes de la liste de surveillance (SEC-02) : comme la liste, administrateur et sécurité seulement (§4.1).
class WatchlistAlertPolicy < ApplicationPolicy
  def index? = can?(WATCHLIST_MANAGE)
  def show? = index?
  def update? = index?

  class Scope < Scope
    def resolve
      can?(WATCHLIST_MANAGE) ? scope.all : scope.none
    end
  end
end
