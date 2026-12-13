# frozen_string_literal: true

# Jetons d'API : relèvent du paramétrage (administrateur).
class ApiTokenPolicy < ApplicationPolicy
  def index? = can?(SETTINGS_MANAGE)
  def create? = index?
  def destroy? = index?

  class Scope < Scope
    def resolve
      can?(SETTINGS_MANAGE) ? scope.all : scope.none
    end
  end
end
