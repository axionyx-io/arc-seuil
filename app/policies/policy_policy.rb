# frozen_string_literal: true

# Règlements de l'entité (ADM-07) : rédaction et versions par l'administrateur.
class PolicyPolicy < ApplicationPolicy
  def index? = can?(SETTINGS_MANAGE)
  def show? = index?
  def create? = index?
  def update? = index?
  def pdf? = index?
  def document? = index?

  class Scope < Scope
    def resolve
      can?(SETTINGS_MANAGE) ? scope.all : scope.none
    end
  end
end
