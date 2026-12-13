# frozen_string_literal: true

# Registre d'un site (REC-01) : qui lit toutes les visites de l'entité (admin, réception, sécurité) ou le registre
# de site ; les autres entités d'un accueil commun relèvent de CrossTenant::SiteRegistry (registry.read_site).
class RegistryPolicy < ApplicationPolicy
  def show? = any?(VISITS_READ_ALL, REGISTRY_READ_SITE)
end
