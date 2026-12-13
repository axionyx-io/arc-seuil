# frozen_string_literal: true

# Connexion unique de l'entité (INT-09). Lire le réglage : roles.manage. Le modifier (fournisseur, secret, domaines) :
# roles.manage ET toutes les permissions attribuables (anti-élévation) : le fournisseur réglé peut émettre des jetons
# dont les groupes ouvrent N'IMPORTE QUEL rôle de l'entité ; seul qui pourrait attribuer chacun de ces rôles peut donc
# choisir le fournisseur.
class SsoProviderPolicy < ApplicationPolicy
  def show? = can?(ROLES_MANAGE)

  def manage?
    can?(ROLES_MANAGE) && (Seuil::Permissions::ALL - [ VISITORS_READ_ALL ] - context.permissions).empty?
  end

  def update? = manage?
  def destroy? = manage?
  def refresh? = manage?
end
