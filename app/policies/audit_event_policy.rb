# frozen_string_literal: true

# Journal d'audit : l'administrateur voit tout, la sécurité ses propres actions (§4.1).
class AuditEventPolicy < ApplicationPolicy
  def index? = any?(AUDIT_READ_ALL, AUDIT_READ_OWN)
  def show? = can?(AUDIT_READ_ALL) || (can?(AUDIT_READ_OWN) && record.actor == user)
  def export? = can?(AUDIT_READ_ALL)

  class Scope < Scope
    def resolve
      return scope.all if can?(AUDIT_READ_ALL)
      return scope.where(actor: user) if can?(AUDIT_READ_OWN)

      scope.none
    end
  end
end
