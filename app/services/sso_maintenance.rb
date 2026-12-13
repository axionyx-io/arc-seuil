# frozen_string_literal: true

# Entretien de nuit de la connexion unique (INT-09), sous la portée de chaque entité :
# - déprovisionnement (G5 INT-09 LOW-3, revue sécurité 0ddf6fc LOW-1) : le fournisseur ne prévient pas d'un départ ; un
#   compte SSO sans connexion depuis `role_max_idle_days` jours (30, proposé, à confirmer par Axionyx) perd les rôles venus
#   de ses groupes (source sso_group) et ses sessions sont fermées ; il les retrouve à sa prochaine connexion si le
#   fournisseur l'accepte encore. Les rôles attribués À LA MAIN restent (décision d'un administrateur). Jamais au point
#   de laisser l'entité sans administrateur actif : ce compte-là garde alors ses rôles (journalisé) ;
# - domaines prouvés par DNS (revue sécurité 0ddf6fc LOW-4) : enregistrement TXT relu ; absent depuis
#   `domain_recheck_grace_days` jours (7, proposé), le domaine redevient « à prouver » (un domaine expiré puis racheté
#   ne garde pas sa preuve). Les domaines prouvés par l'opérateur ne sont pas relus (pas de DNS public).
class SsoMaintenance
  def self.run(now: Time.current)
    CrossTenant::SsoProviders.all_of_active_tenants.each do |provider|
      ActsAsTenant.with_tenant(provider.tenant) { new(provider, now: now).run }
    end
  end

  def initialize(provider, now: Time.current)
    @provider = provider
    @now = now
  end

  def run
    expire_roles
    recheck_domains
  end

  private

  def expire_roles
    cutoff = @now - Authentication::SsoUrls.role_max_idle_days.first.days
    @provider.identities.includes(:user).where("last_login_at IS NULL OR last_login_at < ?", cutoff).find_each do |identity|
      user = identity.user
      assignments = RoleAssignment.where(user: user, source: "sso_group").to_a
      next if assignments.empty?

      expired = ActiveRecord::Base.transaction do
        Tenant.lock.find(@provider.tenant_id) # sérialisé avec les retraits de rôles de l'administration
        assignments.each(&:destroy!)
        raise ActiveRecord::Rollback unless admin_remains?

        true
      end
      record(user, assignments, expired)
    end
  end

  def record(user, assignments, expired)
    after = { "roles" => assignments.map(&:role_id), "last_admin_kept" => !expired }
    Seuil::Audit.record("sso.roles_expired", actor: "sso_expiry", subject: user, after: after)
    return unless expired

    Session.alive.where(user: user).find_each do |session|
      session.disconnect_cable!
      session.destroy
    end
  end

  def admin_remains?
    managing = Role.where(tenant_id: [ nil, @provider.tenant_id ]).select { |role| role.permission?(Seuil::Permissions::ROLES_MANAGE) }.map(&:id)
    RoleAssignment.joins(:user).where(role_id: managing, users: { active: true }).exists?
  end

  def recheck_domains
    grace = Authentication::SsoUrls.domain_grace_days.first.days # borné 1..60 (LOW-7)
    @provider.domains.verified.where(verified_by: "dns").find_each do |domain|
      if domain.dns_proof?
        domain.update!(checked_at: @now, check_failed_since: nil)
        next
      end

      since = domain.check_failed_since || @now
      domain.update!(checked_at: @now, check_failed_since: since)
      next if since > @now - grace

      domain.update!(verified_at: nil, verified_by: nil, check_failed_since: nil)
      Seuil::Audit.record("sso.domain_unverified", actor: "sso_maintenance", subject: @provider,
                                                   after: { "domain" => domain.domain, "failing_since" => since.iso8601 })
    end
  end
end
