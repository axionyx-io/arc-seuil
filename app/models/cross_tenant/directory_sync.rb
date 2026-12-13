# frozen_string_literal: true

module CrossTenant
  # Synchronisation complète de l'annuaire (INT-01), toutes les heures et à la demande d'un administrateur.
  # Seul traitement global qui touche aux comptes de toutes les entités (exception nommée du plan du lot 2,
  # relecture humaine) :
  # - chaque personne de l'annuaire est projetée par Authentication::DirectorySync#upsert (profil, responsable,
  #   rôles par groupe dans chaque entité) ;
  # - un compte d'annuaire absent de la passe, ou désactivé dans l'annuaire, est désactivé et ses sessions sont
  #   fermées ; un compte local de secours (TOTP) n'est jamais touché ;
  # - annuaire injoignable, réponse incomplète ou vide : aucune désactivation, passe arrêtée ;
  # - garde-fou (Q-L2-10) : si la passe désactiverait plus de 20 % des comptes actifs, elle s'arrête sans rien écrire
  #   et l'arrêt est journalisé avec les entités touchées (celles où un compte à désactiver détient un rôle) ;
  # - « forcer » lève le garde-fou seulement pour qui est autorisé sur TOUTES les entités touchées : administrateur
  #   de la plateforme (SEUIL_PLATFORM_ADMINS), ou roles.manage dans chacune ; la portée est revérifiée au moment
  #   de la passe (l'annuaire a pu changer depuis la demande), sinon arrêt « force_scope ».
  # Le journal ne porte que des compteurs (aucun nom, aucun login), dans la chaîne d'audit globale.
  module DirectorySync
    GUARD_RATIO = 0.2
    LOCK_NAME = "seuil_directory_sync"

    Result = Data.define(:status, :reason, :counts)

    module_function

    # status : :synced, :aborted (reason : unavailable, empty, guard, force_scope), :busy (une autre passe tourne) ou
    # :skipped (reason : unlinked, aucun annuaire relié).
    # authorized_tenant_ids : entités où le demandeur d'une passe forcée a roles.manage ; :all pour un administrateur
    # de la plateforme.
    def run(directory: Seuil::Adapters.for(:directory), actor: "directory", force: false, trigger: "schedule",
            authorized_tenant_ids: [])
      # Aucun annuaire relié (« none », défaut en production sans réglage) : rien à synchroniser, jamais une désactivation
      # en masse ni une alerte horaire.
      return Result.new(status: :skipped, reason: :unlinked, counts: {}) if directory.unlinked?

      with_lock do
        people = fetch(directory)
        return abort!(:unavailable, actor, trigger) if people.nil?
        return abort!(:empty, actor, trigger) if people.empty?

        departures = planned_departures(people)
        active = User.where(source: "ldap", active: true).count
        if guard_tripped?(departures.size, active)
          affected = affected_tenant_ids(departures.keys)
          details = { "deactivations" => departures.size, "active" => active,
                      "affected_tenants" => Tenant.where(id: affected).order(:id).pluck(:public_id) }
          return alert_admins!(abort!(:guard, actor, trigger, details), affected) unless force
          return abort!(:force_scope, actor, trigger, details) unless authorized_tenant_ids == :all || (affected - authorized_tenant_ids).empty?
        end

        apply(people, departures, actor, force, trigger)
      end
    end

    # Entités où au moins un des comptes à désactiver détient un rôle.
    def affected_tenant_ids(users)
      ActsAsTenant.without_tenant { RoleAssignment.where(user_id: users.map(&:id)).distinct.pluck(:tenant_id) }
    end

    # Arrêt du garde-fou : un e-mail à chaque administrateur (roles.manage) des entités touchées, dans la langue de
    # l'entité, compteurs seulement ; une fois par jour et par entité (la passe horaire ne doit pas inonder).
    def alert_admins!(result, tenant_ids)
      Tenant.where(id: tenant_ids, active: true).find_each do |tenant|
        ActsAsTenant.with_tenant(tenant) do
          next if Notification.where(template: "admin_mailer.directory_sync_aborted", created_at: Time.current.all_day).exists?

          admin_emails(tenant).each do |email|
            Notifier.email(mailer: "AdminMailer", action: "directory_sync_aborted", to: email, locale: tenant.default_locale, visit: nil,
                           params: { tenant: tenant, deactivations: result.counts["deactivations"], active: result.counts["active"] })
          end
        end
      end
      result
    end

    def admin_emails(tenant) = TenantAdmins.emails(tenant)

    def platform_admin?(user)
      user.present? && Array(Seuil.config[:platform_admins]).include?(user.login)
    end

    # Dernière passe (terminée ou arrêtée), pour l'écran « Annuaire » de l'administrateur : compteurs seulement.
    def last_run
      event = ActsAsTenant.without_tenant do
        AuditEvent.where(tenant_id: nil, action: %w[directory.synced directory.sync_aborted]).order(:id).last
      end
      event && { action: event.action, occurred_at: event.occurred_at, data: event.after_data }
    end

    # Heure de la dernière passe demandée par cette entité (retour à l'écran, INT-01) ; nil s'il n'y en a jamais eu.
    def last_request_at(tenant)
      ActsAsTenant.with_tenant(tenant) { AuditEvent.where(action: "directory.sync_requested").maximum(:occurred_at) }
    end

    # Une passe a-t-elle été demandée par cette entité depuis cet instant (une demande par 5 min et par entité : un
    # administrateur ne peut pas monopoliser la fenêtre des autres) ?
    def requested_since?(time, tenant:)
      ActsAsTenant.with_tenant(tenant) { AuditEvent.where(action: "directory.sync_requested", occurred_at: time..).exists? }
    end

    # Plus de 20 % des comptes actifs (Q-L2-10), dès le premier compte : sur un petit annuaire, un départ isolé
    # demande donc une passe forcée par un administrateur autorisé.
    def guard_tripped?(departures, active)
      departures.positive? && departures > active * GUARD_RATIO
    end

    def fetch(directory)
      people = []
      directory.each_user { |person| people << person }
      people
    rescue Seuil::Adapters::Directory::Base::Unavailable
      nil
    end

    # Comptes d'annuaire actifs à désactiver : absents de la passe (ni GUID ni login retrouvés), ou désactivés
    # dans l'annuaire. => { user => "absent" | "disabled" }
    def planned_departures(people)
      by_guid = people.index_by(&:guid)
      by_login = people.index_by(&:login)
      User.where(source: "ldap", active: true).find_each.with_object({}) do |user, plan|
        person = by_guid[user.ad_guid] || by_login[user.login]
        if person.nil?
          plan[user] = "absent"
        elsif !person.active
          plan[user] = "disabled"
        end
      end
    end

    def apply(people, departures, actor, force, trigger)
      counts = { "seen" => people.size, "created" => 0, "updated" => 0, "reactivated" => 0, "deactivated" => 0, "conflicts" => 0 }
      # Désactivations d'abord : la projection d'une personne désactivée dans l'annuaire passerait sinon le compte
      # à inactif sans fermer ses sessions ni journaliser.
      departures.each do |user, reason|
        deactivate!(user, reason, actor)
        counts["deactivated"] += 1
      end
      sync = ::Authentication::DirectorySync.new
      people.each do |person|
        user = User.find_by(ad_guid: person.guid) || User.find_by(login: person.login, source: "ldap")
        next if user.nil? && !person.active # compte désactivé jamais connu de Seuil : rien à projeter

        was_active = user&.active
        begin
          user = sync.upsert(person)
        rescue ::Authentication::DirectorySync::LoginTaken
          counts["conflicts"] += 1 # login d'un compte de secours ou SSO : personne sautée, la passe continue
          next
        end
        counts[user.previously_new_record? ? "created" : "updated"] += 1
        next unless was_active == false && user.active

        reactivated!(user, actor)
        counts["reactivated"] += 1
      end
      link_managers(people)
      Seuil::Audit.record("directory.synced", actor: actor, tenant: nil,
                                              after: counts.merge("trigger" => trigger, "forced" => force))
      # Journal de chaque entité active : la passe et son déclenchement, jamais un compteur de l'installation (audit
      # neutre du 26/11 : « la synchronisation automatique n'est pas journalisée »).
      Tenant.active.find_each do |tenant|
        Seuil::Audit.record("directory.synced", actor: actor, tenant: tenant, after: { "trigger" => trigger, "scope" => "installation" })
      end
      Result.new(status: :synced, reason: nil, counts: counts)
    end

    # Deuxième passe : un responsable créé après son collaborateur dans la même passe.
    def link_managers(people)
      people.each do |person|
        next if person.manager_login.blank?

        user = User.find_by(ad_guid: person.guid)
        manager = User.find_by(login: person.manager_login)
        user.update!(manager: manager) if user && manager && user.manager_id != manager.id
      end
    end

    def deactivate!(user, reason, actor)
      return unless user.active

      user.update!(active: false, deactivated_at: Time.current)
      user.sessions.each(&:disconnect_cable!)
      closed = user.sessions.delete_all
      Seuil::Audit.record("user.deactivated", actor: actor, tenant: nil, subject: user,
                                              after: { "reason" => reason, "sessions_closed" => closed })
    end

    def reactivated!(user, actor)
      user.update!(deactivated_at: nil)
      Seuil::Audit.record("user.reactivated", actor: actor, tenant: nil, subject: user)
    end

    def abort!(reason, actor, trigger, details = {})
      Rails.logger.warn({ event: "directory.sync_aborted", reason: reason }.to_json)
      Seuil::Audit.record("directory.sync_aborted", actor: actor, tenant: nil,
                                                    after: details.merge("reason" => reason.to_s, "trigger" => trigger))
      Result.new(status: :aborted, reason: reason, counts: details)
    end

    # Une seule passe à la fois (tâche horaire et demande manuelle) : verrou applicatif MySQL sans attente.
    def with_lock
      conn = User.connection
      locked = conn.select_value("SELECT GET_LOCK(#{conn.quote(LOCK_NAME)}, 0)").to_i == 1
      return Result.new(status: :busy, reason: nil, counts: {}) unless locked

      yield
    ensure
      conn.execute("SELECT RELEASE_LOCK(#{conn.quote(LOCK_NAME)})") if locked
    end
  end
end
