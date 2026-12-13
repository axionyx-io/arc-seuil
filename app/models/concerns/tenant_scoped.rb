# frozen_string_literal: true

# Portée par entité (ADR-0003) : colonne tenant_id, acts_as_tenant, tenant_id figé après création.
# Tout modèle métier inclut ce concern ; spec/isolation vérifie qu'aucune table à tenant_id n'y échappe.
module TenantScoped
  extend ActiveSupport::Concern

  included do
    # optional: true retire la validation implicite de belongs_to ; la présence est exigée ci-dessous,
    # sauf pour les rares modèles qui déclarent tenant_optional? (événements d'audit globaux).
    acts_as_tenant :tenant, optional: true
    attr_readonly :tenant_id
    validates :tenant, presence: true, unless: :tenant_optional?
  end

  # Les seuls enregistrements sans entité sont les événements d'audit globaux (connexion avant le
  # choix d'une entité) ; ils ne sont lisibles que par CrossTenant::AuditTrail.
  def tenant_optional?
    false
  end
end
