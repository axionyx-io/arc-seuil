# frozen_string_literal: true

# Types de visiteurs et champs de formulaire (ADM-04, ADM-05) : paramétrage par l'administrateur.
class VisitorTypePolicy < ApplicationPolicy
  def index? = can?(SETTINGS_MANAGE)
  def show? = index?
  def create? = index?
  def update? = index?
  def destroy? = index?

  class Scope < Scope
    def resolve
      can?(SETTINGS_MANAGE) ? scope.active : scope.none # un type retiré n'est plus administré
    end
  end
end
