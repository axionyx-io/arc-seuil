# frozen_string_literal: true

# Visites (§4.1) : registre complet pour admin/réception/sécurité (lecture), propres visites pour
# l'hôte ; pré-enregistrement pour tout hôte (admin, réception) ou pour soi (hôte). Un assistant (NOT-05) traite les
# visites des hôtes qui lui ont délégué comme les siennes, avec ses seules permissions « own ».
class VisitPolicy < ApplicationPolicy
  def index? = any?(VISITS_READ_ALL, VISITS_READ_OWN)
  def show? = can?(VISITS_READ_ALL) || (can?(VISITS_READ_OWN) && own?)
  def create? = can?(VISITS_CREATE_ANY) || (can?(VISITS_CREATE_OWN) && own?)
  def update? = create?
  def destroy? = create?
  # Accès au formulaire de pré-enregistrement, avant de connaître l'hôte (VIS-02).
  def create_any_or_own? = any?(VISITS_CREATE_ANY, VISITS_CREATE_OWN)
  def create_any? = can?(VISITS_CREATE_ANY)
  def export? = can?(EXPORT_ALL)

  class Scope < Scope
    def resolve
      return scope.all if can?(VISITS_READ_ALL)
      return scope.where(host_user_id: [ user.id, *context.delegator_ids ]) if can?(VISITS_READ_OWN)

      scope.none
    end
  end

  private

  def own?
    record.respond_to?(:host_user_id) && (record.host_user_id == user.id || context.delegator_ids.include?(record.host_user_id))
  end
end
