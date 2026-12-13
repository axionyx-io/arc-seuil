# frozen_string_literal: true

# Carnet d'adresses des visiteurs (VIS-10, CDC : « personnel pour l'hôte, global en lecture pour la réception »,
# ADR-0024) :
#   - visitors.read_all (réception) : tout le carnet, carnets personnels des hôtes compris, en lecture ;
#   - visits.create_any sans elle (administrateur) : le carnet partagé de l'entité et son propre carnet ;
#   - visits.create_own (hôte) : son seul carnet personnel ;
#   - visits.read_all seule (sécurité) : aucun accès au carnet.
# Seul le carnet partagé est modifiable par qui pré-enregistre pour tout hôte ; un carnet personnel, par son hôte.
class VisitorPolicy < ApplicationPolicy
  def index? = any?(VISITORS_READ_ALL, VISITS_CREATE_ANY, VISITS_CREATE_OWN)
  def show? = index? && Scope.new(context, Visitor).resolve.exists?(record.id)
  def create? = any?(VISITS_CREATE_ANY, VISITS_CREATE_OWN)
  def update? = show? && (record.owner_user_id.nil? ? can?(VISITS_CREATE_ANY) : record.owner_user_id == user.id)
  # Import d'un carnet (guide de migration SaaS) : dans le carnet partagé pour qui le modifie, dans son propre carnet
  # pour qui pré-enregistre.
  def import_shared? = can?(VISITS_CREATE_ANY)
  def import_own? = create?
  # Retrait de l'accord SMS durable (rappels) : qui voit la fiche, réception comprise (décision 21h33 : « la fiche contact
  # par l'accueil »). Un retrait ne fait que protéger la personne.
  def sms_consent? = show?
  # Téléphone de la fiche contact (décisions d'Axionyx 23h18 et 02h43) : carnet partagé → réception et administrateur
  # (visits.create_any) ; carnet PERSONNEL d'un hôte → son seul propriétaire, jamais la réception qui le lit seulement ni
  # un autre hôte. Seule voie d'un numéro de fiche (mêmes règles pour tous : retrait de l'accord durable, journal).
  def phone?
    return false unless show?

    record.owner_user_id.nil? ? can?(VISITS_CREATE_ANY) : record.owner_user_id == user.id
  end

  # Une fiche anonymisée par la purge ou l'effacement (Visitor.listed) n'est dans aucun carnet : ni liste, ni recherche,
  # ni fiche, ni réutilisation à la création d'une visite (observation du contrôle qualité du 28/11).
  class Scope < Scope
    def resolve
      return scope.listed if can?(VISITORS_READ_ALL)
      return scope.listed.where(owner_user_id: [ nil, user.id ]) if can?(VISITS_CREATE_ANY)
      return scope.listed.where(owner_user_id: user.id) if can?(VISITS_CREATE_OWN)

      scope.none
    end
  end
end
