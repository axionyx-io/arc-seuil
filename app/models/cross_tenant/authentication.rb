# frozen_string_literal: true

module CrossTenant
  # Lectures nécessaires AVANT qu'un tenant soit connu : au moment d'authentifier un jeton d'API ou
  # de lister les entités d'un utilisateur qui vient de se connecter. Seul point autorisé à lever la
  # portée pour ces deux besoins (ADR-0003, cop Seuil/NoWithoutTenant).
  module Authentication
    module_function

    # Jeton d'API utilisable correspondant au clair fourni, toutes entités confondues.
    def api_token(token)
      ActsAsTenant.without_tenant { ApiToken.usable.find_by_token(:token_digest, token) }
    end

    # Lien visiteur correspondant au jeton brut (après vérification de signature par VisitLink).
    def visit_link(raw_token)
      ActsAsTenant.without_tenant { VisitLink.find_by_token(:token_digest, raw_token) }
    end

    # Entités (actives) dans lesquelles l'utilisateur détient au moins un rôle.
    def tenants_for(user)
      return Tenant.none if user.nil?

      ids = ActsAsTenant.without_tenant { RoleAssignment.where(user_id: user.id).distinct.pluck(:tenant_id) }
      Tenant.active.where(id: ids).order(:name)
    end

    # Double authentification exigée par au moins une des entités (actives) où l'utilisateur a un rôle (SECU-03, 2FA tous
    # comptes, ajout Axionyx 27/11) : la règle la plus stricte s'applique.
    def two_factor_required?(user)
      tenants_for(user).exists?(two_factor_required: true)
    end

    # Rôles de l'utilisateur dans une entité donnée (sans changer le tenant courant).
    def roles_for(user, tenant)
      return Role.none if user.nil? || tenant.nil?

      ActsAsTenant.with_tenant(tenant) { Role.where(id: RoleAssignment.where(user_id: user.id).select(:role_id)) }
    end
  end
end
