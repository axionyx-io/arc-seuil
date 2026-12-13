# frozen_string_literal: true

module CrossTenant
  # Lectures de la connexion unique (INT-09) AVANT qu'une entité soit connue : quel fournisseur OIDC sert le domaine
  # d'une adresse, et le fournisseur d'une connexion en cours. Seuls les domaines PROUVÉS d'un fournisseur ACTIVÉ d'une
  # entité active comptent (ADR-0003, cop Seuil/NoWithoutTenant).
  module SsoProviders
    module_function

    def any_enabled?
      ActsAsTenant.without_tenant { SsoProvider.enabled.joins(:domains).merge(SsoDomain.verified).exists? }
    end

    # Fournisseur du domaine de l'adresse, ou nil.
    def for_email(email)
      domain = email.to_s.split("@", 2).last.to_s.strip.downcase
      return nil if domain.empty?

      record = ActsAsTenant.without_tenant { SsoDomain.verified.includes(sso_provider: :tenant).find_by(domain: domain) }
      usable(record&.sso_provider)
    end

    # Fournisseur d'une connexion en cours (identifiant public gardé dans la session), ou nil s'il a été désactivé.
    def find_enabled(public_id)
      usable(ActsAsTenant.without_tenant { SsoProvider.includes(:tenant).find_by(public_id: public_id.to_s) })
    end

    # Fournisseur d'une entité active, activé ou non (relecture des clés demandée depuis l'écran avant l'activation).
    def find(public_id)
      provider = ActsAsTenant.without_tenant { SsoProvider.includes(:tenant).find_by(public_id: public_id.to_s) }
      provider if provider&.tenant&.active?
    end

    # Tous les fournisseurs (activés ou non) des entités actives : entretien de nuit (rôles sans connexion, domaines).
    def all_of_active_tenants
      ActsAsTenant.without_tenant { SsoProvider.includes(:tenant).to_a }.select { |provider| provider.tenant.active? }
    end

    # Fournisseurs activés de toutes les entités actives (rafraîchissement des métadonnées en tâche de fond).
    def all_enabled
      ActsAsTenant.without_tenant { SsoProvider.enabled.includes(:tenant).to_a }.select { |provider| provider.tenant.active? }
    end

    def usable(provider)
      provider if provider&.enabled? && provider.tenant&.active?
    end
  end
end
