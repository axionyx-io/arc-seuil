# frozen_string_literal: true

# Employé déclaré de la liste d'une évacuation, pris en photo (nom chiffré, service) au début de l'évacuation, ou à sa fin
# pour qui a été déclaré pendant (V2-1, URG-06 ; contrôle du code du lot A, majeur 1) : l'appel nominal terminé, le
# rapport et son PDF ne changent plus quand la personne est ensuite désactivée ou retirée du site. Appartient à l'entité
# de l'EMPLOYÉ ; l'évacuation peut être celle d'une autre entité du même site (Q-L2-2) : écrit et lu seulement par
# CrossTenant::Emergency (relecture humaine), comme les marques d'appel.
class EvacuationStaff < ApplicationRecord
  self.table_name = "evacuation_staff"

  include TenantScoped

  encrypts :name

  belongs_to :evacuation
  belongs_to :site_staff

  validates :name, presence: true
  validates :site_staff_id, uniqueness: { scope: :evacuation_id }

  # L'évacuation peut appartenir à une autre entité du site (Q-L2-2) ; vérifié par CrossTenant::Emergency.
  def validate_tenant_association?(association)
    association.name != :evacuation && super
  end
end
