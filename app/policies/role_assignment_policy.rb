# frozen_string_literal: true

# Gestion des rôles : administrateur seulement (§4.1).
class RoleAssignmentPolicy < ApplicationPolicy
  def index? = can?(ROLES_MANAGE)
  def create? = index?
  def destroy? = index?
end
