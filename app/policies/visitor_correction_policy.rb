# frozen_string_literal: true

# Propositions « Corrections du visiteur » (point 2 de la fiche V2) : qui peut modifier la fiche montrée à la borne
# (VisitorPolicy#update? : carnet partagé → visits.create_any ; carnet personnel → son propriétaire seul) les voit, les
# applique ou les ignore. Le téléphone proposé suit en plus VisitorPolicy#phone? (sinon masqué et non appliqué).
class VisitorCorrectionPolicy < ApplicationPolicy
  def index? = VisitorPolicy.new(context, Visitor).index?
  def apply? = visitor_policy.update?
  def ignore? = apply?
  def phone? = visitor_policy.phone?

  private

  def visitor_policy = VisitorPolicy.new(context, record.visitor)

  class Scope < Scope
    def resolve
      visitors = VisitorPolicy::Scope.new(context, Visitor).resolve
      editable = if can?(VISITS_CREATE_ANY) then visitors.where(owner_user_id: [ nil, user.id ])
      elsif can?(VISITS_CREATE_OWN) then visitors.where(owner_user_id: user.id)
      else visitors.none
      end
      scope.where(visitor_id: editable.select(:id))
    end
  end
end
