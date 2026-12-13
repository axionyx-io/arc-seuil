# frozen_string_literal: true

# Liste de surveillance (§4.1, SEC-01) : admin et sécurité seulement, chaque consultation journalisée.
class WatchlistEntryPolicy < ApplicationPolicy
  def index? = can?(WATCHLIST_MANAGE)
  def show? = index?
  def create? = index?
  def update? = index?
  def destroy? = index?

  class Scope < Scope
    def resolve
      can?(WATCHLIST_MANAGE) ? scope.all : scope.none
    end
  end
end
