# frozen_string_literal: true

# Présence de l'employé lui-même (OPT-02) : tout collaborateur qui a un rôle dans l'entité courante pointe SA présence
# et gère SON QR personnel ; personne ne lit ici la présence d'un autre (la liste d'urgence le fait, evacuation.manage).
class EmployeePresencePolicy < ApplicationPolicy
  def show? = context.permissions.any?
  def update? = show?
end
