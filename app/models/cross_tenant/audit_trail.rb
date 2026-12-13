# frozen_string_literal: true

module CrossTenant
  # Journal d'audit hors entité : événements globaux (connexions avant le choix d'une entité, échecs
  # de connexion, comptes de secours) écrits et lus sans portée, et vérification de la chaîne.
  # Seul point autorisé à lever la portée pour le journal (ADR-0006, cop Seuil/NoWithoutTenant).
  module AuditTrail
    module_function

    def write_global(attributes)
      ActsAsTenant.without_tenant { Seuil::Audit.persist(attributes.merge(tenant: nil)) }
    end

    def last_global
      ActsAsTenant.without_tenant { AuditEvent.where(tenant_id: nil).order(:id).last }
    end

    # Connexions dans le journal d'une entité (ADM-10, SECU-06 ; audit de recette du 17/11) : la
    # connexion précède le choix d'une entité, elle est écrite dans la chaîne GLOBALE (tenant_id nul) et restait
    # invisible. Le journal d'une entité y ajoute les événements de session de ses SEULS membres (comptes qui y ont un
    # rôle) : connexion, échec de connexion (compte membre désigné par son identifiant), déconnexion. Aucune autre
    # entité n'y paraît : l'événement ne dit pas quelle entité a été choisie ensuite (session.tenant_selected est écrit
    # dans la chaîne de cette entité-là). `actor` : restreint aux événements de ce compte (audit.read_own).
    SESSION_ACTIONS = %w[session.login session.login_failed session.logout].freeze
    # Suspension de la double authentification d'un compte membre (point 5, G3 d'Axionyx du 28/11) : écrite dans la
    # chaîne globale (le compte peut servir plusieurs entités), visible dans le journal de chacune de SES entités ; de même
    # sa levée par la console (seuil:unlock, seuil:recette:unlock ; G5 finale d'Axionyx du 28/11).
    MEMBER_ACCOUNT_ACTIONS = %w[two_factor.suspended two_factor.unlocked rescue_account.unlocked rate_limit.reset].freeze

    def journal(tenant, actor: nil)
      ActsAsTenant.without_tenant do
        members = User.where(id: RoleAssignment.where(tenant_id: tenant.id).select(:user_id))
        members = members.where(id: actor.id) if actor
        own = AuditEvent.where(tenant_id: tenant.id)
        own = own.where(actor: actor) if actor
        global = AuditEvent.where(tenant_id: nil, action: SESSION_ACTIONS)
        own.or(global.where(actor_type: "User", actor_id: members.select(:id)))
           .or(global.where(action: "session.login_failed", actor_id: nil, actor_label: members.select(:login)))
           .or(AuditEvent.where(tenant_id: nil, action: MEMBER_ACCOUNT_ACTIONS, subject_type: "User", subject_id: members.select(:id)))
      end
    end

    def global_events
      ActsAsTenant.without_tenant { AuditEvent.where(tenant_id: nil).chronological.to_a }
    end

    def events_for(tenant)
      return global_events if tenant.nil?

      ActsAsTenant.with_tenant(tenant) { AuditEvent.chronological.to_a }
    end
  end
end
