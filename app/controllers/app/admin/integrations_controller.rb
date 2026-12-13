# frozen_string_literal: true

module App
  module Admin
    # État des intégrations de l'entité (INT-01 à 07) : adaptateur configuré pour chaque domaine et son mode
    # (simulation, contrat non vérifié, réel). Jamais de faux « connecté » : un domaine n'est dit relié à un système
    # réel que si l'adaptateur n'est ni simulé ni écrit sur un contrat supposé ; le contrôle d'accès montre la date de
    # sa dernière opération réelle réussie.
    class IntegrationsController < BaseController
      def show
        authorize current_tenant, :settings?
        domains = Seuil::Adapters::DOMAINS.map { |domain| Seuil::Adapters.describe(domain, tenant: current_tenant) }
        domains += WalletPass.describe # pass visiteur (OPT-03), réglé pour l'installation entière
        # INT-12 (revue 9c594d1, LOW) : SMS envoyés par le compte propre de l'entité ou par celui de la plateforme.
        domains.each { |d| d[:account] = current_tenant.sms_gateway_override ? "tenant" : "platform" if d[:domain] == "sms" }
        domains.each { |d| demo_display!(d) } if Seuil::Demo.enabled?
        payload = { integrations: domains, access_control: access_control_activity, resilience: resilience, demo: Seuil::Demo.enabled? }
        # Invitation simulée saisie à l'heure du site par défaut (même règle que DemoInvitationsController#parse_time).
        payload[:demo_invitation_zone] = default_site(current_tenant.sites.to_a)&.time_zone if Seuil::Demo.enabled?
        # Panne simulée (démonstration seulement, DemoOutage) : état des interrupteurs et e-mails retenus.
        payload.merge!(demo_outages: DemoOutage.state(current_tenant), demo_queued_emails: DemoOutage.queued_emails) if DemoOutage.allowed?
        render json: payload
      end

      private

      # Affichage sur l'instance de démonstration seulement (refonte visuelle du 27/11, point 12) ; la règle de remise
      # (Seuil::Adapters.describe, deliverable?) n'est pas changée :
      # - messagerie : tout e-mail de la démonstration arrive dans sa propre boîte de réception, aucun ne sort ; jamais
      #   « système réel ». Seulement si le réglage SMTP réel vise la boîte interne (Seuil::Demo.internal_mailbox?) :
      #   un relais SMTP réel reste « réel » ;
      # - boîte des invitations non reliée ou simulée : l'invitation Outlook se dépose par le formulaire de l'écran ;
      # - annuaire relié (LDAP, AD, OIDC) : c'est l'annuaire de test de la démonstration (entités fictives seulement,
      #   Seuil::Demo.guard!), jamais « système réel ».
      def demo_display!(row)
        case row[:domain]
        when "directory"
          row.merge!(mode: "demo_directory") if row[:mode] == "real"
        when "messaging"
          row.merge!(adapter: "demo_inbox", label: nil, simulated: true, mode: "demo_inbox") if row[:adapter] == "smtp" && Seuil::Demo.internal_mailbox?
        when "mailbox"
          row.merge!(adapter: "demo_form", label: nil, simulated: true, mode: "demo_form") if %w[none simulated].include?(row[:mode])
        end
      end

      # Préparation à une panne (leçon de la panne Microsoft 365 du 12-13/11/2026), vue AVANT qu'elle arrive :
      # - comptes de secours : comptes locaux actifs, TOTP activé, qui peuvent lancer l'évacuation dans l'entité ; seule
      #   connexion possible si l'annuaire (LDAP, AD, Entra ID) tombe. Nombre seulement, jamais de login ;
      # - transport e-mail de secours configuré ou non ;
      # - copie locale de l'annuaire : dernière synchronisation d'un hôte de l'entité (recherche d'hôte en panne) ;
      # - relais SMTP aux identifiants refusés (535, G5 2d93bdd, LOW Axionyx) : « misconfigured » tant qu'aucun
      #   e-mail de l'entité n'est reparti par SMTP depuis le dernier refus ; date du refus seulement, jamais l'identifiant.
      #   Lu dans le journal DE L'ENTITÉ, jamais celui d'une autre (isolation) : le relais est celui de l'installation, et
      #   en Cloud c'est l'exploitant qui le suit et le répare (journal messaging.misconfigured ; revue 8b282ac, LOW).
      def resilience
        { rescue_accounts: rescue_accounts, messaging_fallback: Seuil.config.dig(:adapters, :messaging_fallback).presence,
          directory_mirror_synced_at: directory_mirror_synced_at, smtp_auth: smtp_auth }
      end

      SMTP_SENT_LOOKBACK = 200

      def smtp_auth
        refused_at = AuditEvent.where(action: "messaging.misconfigured").maximum(:occurred_at)
        return { state: "ok", last_refused_at: nil } if refused_at.nil?

        sent = AuditEvent.where(action: "notification.sent").where(occurred_at: refused_at..).order(id: :desc)
                         .limit(SMTP_SENT_LOOKBACK).any? { |event| sent_by_smtp?(event) }
        { state: sent ? "ok" : "misconfigured", last_refused_at: refused_at }
      end

      # Le journal nomme le transport de secours quand il a servi ; sinon le message est parti par le principal.
      def sent_by_smtp?(event)
        transport = event.after_data&.dig("transport")
        (transport || Seuil::Adapters.name_for(:messaging)).to_s == "smtp"
      end

      def rescue_accounts
        ids = RoleAssignment.distinct.pluck(:user_id)
        User.where(id: ids, source: "local", active: true).where.not(otp_enabled_at: nil)
            .count { |user| AuthContext.new(user, current_tenant).can?(Seuil::Permissions::EVACUATION_MANAGE) }
      end

      def directory_mirror_synced_at
        User.where(id: RoleAssignment.where(source: "ad_group").select(:user_id), source: "ldap").maximum(:last_synced_at)
      end

      def access_control_activity
        # « Réel » : ni simulateur, ni connecteur sur contrat non vérifié (G5 PC2).
        real = Badge.where.not(adapter: [ nil, "fake" ]).where.not("adapter LIKE ?", "%-simulator").where.not("adapter LIKE ?", "%-unverified")
        # Simulés (factice, simulateur) à part, jamais comptés comme réels : en démonstration, « dernier badge émis : aucun »
        # juste après une émission simulée (tour du CDC du 28/11, lot B, B3). Un contrat non vérifié n'est ni l'un ni l'autre.
        simulated = Badge.where(adapter: "fake").or(Badge.where("adapter LIKE ?", "%-simulator"))
        { last_real_issue_at: real.maximum(:issued_at), last_real_revoke_at: real.maximum(:deactivated_at),
          last_simulated_issue_at: simulated.maximum(:issued_at), last_simulated_revoke_at: simulated.maximum(:deactivated_at),
          failing: Badge.where(sync_state: "failed").or(Badge.where(sync_state: "deactivating").where.not(failing_since: nil)).count,
          alerts: Badge.where.not(alerted_at: nil).where.not(sync_state: "deactivated").count }
      end
    end
  end
end
