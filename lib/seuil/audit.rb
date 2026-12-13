# frozen_string_literal: true

module Seuil
  # Écriture et vérification du journal d'audit (SECU-06). Une seule porte d'entrée :
  #   Seuil::Audit.record("kiosk.revoked", subject: kiosk, before: {…}, after: {…})
  # L'acteur, l'entité, l'IP et l'identifiant de requête viennent de Current.
  module Audit
    ACTIONS = %w[
      session.login session.login_failed session.logout session.tenant_selected session.locked rate_limit.reset
      rescue_account.created rescue_account.otp_enabled rescue_account.locked rescue_account.unlocked
      two_factor.enrolled two_factor.suspended two_factor.unlocked two_factor.reset two_factor.sessions_closed
      role.granted role.revoked user.relinked role.created role.updated role.deleted roles.synced install.completed group_mapping.created group_mapping.deleted
      sso.configured sso.removed sso.domain_added sso.domain_verified sso.domain_removed sso.account_created sso.domain_unverified sso.roles_expired
      directory.sync_requested directory.synced directory.sync_aborted user.deactivated user.reactivated
      kiosk.activation_code_issued kiosk.activated kiosk.revoked kiosk.created kiosk.updated
      api_token.issued api_token.revoked
      visit_link.issued visit_link.revoked visit_link.shown
      export.created
      watchlist.viewed watchlist.changed watchlist.created watchlist.updated watchlist.deleted watchlist.reviewed
      watchlist_alert.raised watchlist_alert.read watchlist_alert.cleared watchlist_alert.confirmed
      watchlist_share.consulted
      task.confirmed email_template.updated retention_rule.updated questionnaire.submitted visitor_document.downloaded
      notification_preference.updated delegation.granted delegation.revoked
      webhook.created webhook.updated webhook.deleted webhook.failed
      subject.searched subject.exported subject.erased
      purge.executed purge.failed backup.created backup.restored
      cross_tenant.read
      settings.changed
      tenant.updated tenant.sms_credentials_changed site.created site.updated site.deleted site_tenant.updated
      visitor_type.created visitor_type.updated visitor_type.deleted form_field.created form_field.updated form_field.deleted
      journey.draft_saved journey.draft_restored journey.version_frozen
      policy.created policy.updated policy.activated
      kiosk.previewed kiosk.design_opened kiosk.preview_rejected kiosk.search kiosk.walkin_refused check_in.arrived check_in.photo_taken check_in.photo_viewed check_in.overstay_alerted kiosk.qr_rejected policy.signed check_in.left policy.paper_acknowledged kiosk.remote_issued kiosk.remote_opened kiosk.remote_rejected kiosk.remote_used kiosk.returning
      notification.queued notification.sent notification.failed notification.demo_relayed messaging.misconfigured
      visit.created visit.updated visit.cancelled visit.no_show visitor_book.imported visit.sms_consent visit.visitor_locale visitor_book.phone_changed visitor.correction_applied visitor.correction_ignored kiosk.visitor_correction_proposed
      visit.approval_requested visit.no_approver visit.approved visit.refused
      badge.requested badge.issued badge.failed badge.revoked badge.number_set badge.cancelled
      label.printed label.failed
      wifi.issued wifi.revoked wifi.failed wifi.purged
      intranet.published intranet.withdrawn intranet.failed
      evacuation.started evacuation.ended roll_call.marked roll_call.unmarked evacuation.sms_sent evacuation.sms_delivered evacuation.sms_failed
      evacuation.sms_none
      emergency.offline_copy
      employee_qr.issued employee_presence.left employee_presence.leave_refused
      site_staff.created site_staff.updated site_staff.deleted site_staff.imported
      parcel.received parcel.reminded parcel.collected parcel.returned parcel.label_viewed parcel.signature_viewed
      invitation.received invitation.confirmed invitation.dismissed inbound.ambiguous
      demo.outage_started demo.outage_ended demo.dates_shifted
      kiosk_release.scheduled kiosk_release.rescheduled kiosk_release.cancelled kiosk_release.published kiosk_layout.updated
    ].freeze

    module_function

    def record(action, subject: nil, before: nil, after: nil, actor: Current.actor, tenant: ActsAsTenant.current_tenant,
               ip: Current.ip, user_agent: Current.user_agent, request_id: Current.request_id, occurred_at: Time.current)
      raise ArgumentError, "action d'audit inconnue : #{action}" unless ACTIONS.include?(action.to_s)

      # Visiteur agissant par lien (VIS-05) : son adresse IP et son navigateur, données personnelles, ne sont jamais
      # scellés dans le journal (relecture b16).
      ip = user_agent = nil if actor.is_a?(VisitLink)

      # Sujet et acteur gardés en (type, id) dès l'appel : l'écriture peut être différée à la fin de la transaction,
      # après la suppression du sujet (type de visiteur supprimé…) ; elle ne dépend plus de l'objet.
      record_actor = actor.is_a?(ApplicationRecord) ? actor : nil
      attributes = {
        actor_type: record_actor&.class&.polymorphic_name, actor_id: record_actor&.id, actor_label: label_for(actor),
        action: action.to_s, subject_type: subject&.class&.polymorphic_name, subject_id: subject&.id,
        before: before && JSON.generate(before), after: after && JSON.generate(after),
        ip: ip, user_agent: user_agent&.first(255), request_id: request_id, occurred_at: occurred_at
      }

      # Dans une transaction applicative, l'événement est écrit JUSTE AVANT la validation (before_commit de la
      # transaction ; annulé avec elle) : le verrou de chaîne (ligne d'ancre) est ainsi toujours le DERNIER verrou pris
      # par une transaction, donc jamais en ordre inverse d'un verrou de ligne (G5 SECU-06, MEDIUM 1). Hors transaction
      # applicative (ou sous la transaction non joignable des tests), il est écrit tout de suite.
      connection = AuditEvent.connection
      transaction = connection.current_transaction
      return write!(tenant, attributes) unless connection.transaction_open? && transaction.joinable?

      defer(connection, transaction, tenant, attributes)
      nil
    end

    # Attente des événements d'une transaction (contre-G5 SECU-06) : une file par fil et par connexion (jamais d'état
    # posé sur un objet interne de Rails), un tampon par transaction ou savepoint où un événement est enregistré :
    # - savepoint annulé : son tampon est retiré (after_rollback ; les tampons des savepoints validés en dessous lui
    #   ont été rattachés par Rails avec leurs rappels) ;
    # - savepoint validé : ses rappels remontent au parent ; rien n'est perdu ;
    # - validation de la transaction RACINE : le premier rappel before_commit vide TOUTE la file de la connexion,
    #   triée de façon stable par chaîne (globale d'abord, puis entités par id) : deux transactions prennent toujours
    #   les ancres dans le même ordre, donc jamais d'interblocage entre chaînes ; les rappels suivants trouvent la
    #   file vide. Un échec au vidage fait échouer la validation : l'opération est annulée (fail-closed).
    def defer(connection, transaction, tenant, attributes)
      buffers = (Thread.current[:seuil_audit_buffers] ||= {})[connection.object_id] ||= []
      buffer = buffers.find { |b| b[:transaction].equal?(transaction) }
      unless buffer
        buffer = { transaction: transaction, entries: [] }
        buffers << buffer
        transaction.before_commit { flush!(connection) }
        transaction.after_rollback { buffers.delete(buffer) }
      end
      buffer[:entries] << [ tenant, attributes ]
    end

    # Fin d'une unité de travail (requête, tâche ; exécuteur de Rails, config/initializers/audit.rb) : une file encore
    # présente appartient à une transaction qui n'a été ni validée ni annulée normalement (requête interrompue) ; elle
    # est jetée, jamais écrite par l'unité suivante du même fil, et signalée par des comptes, sans donnée personnelle.
    def discard_pending!
      buffers = Thread.current[:seuil_audit_buffers]
      return if buffers.blank?

      entries = buffers.values.flatten.sum { |buffer| buffer[:entries].size }
      Thread.current[:seuil_audit_buffers] = nil
      Rails.logger.warn({ event: "audit.discarded", entries: entries }.to_json) if entries.positive?
    end

    def flush!(connection)
      buffers = Thread.current[:seuil_audit_buffers]&.delete(connection.object_id) || []
      entries = buffers.flat_map { |b| b[:entries] }
      entries.each_with_index.sort_by { |(chain, _), index| [ chain&.id || 0, index ] }.each { |(chain, attrs), _| write!(chain, attrs) }
    end

    # Écrit un événement sous le verrou de sa chaîne : la ligne d'ancre, lue en FOR UPDATE (verrou de ligne InnoDB, vu
    # par la détection d'interblocage ; ligne qui existe dès la création de l'entité, donc sans verrou d'intervalle
    # partagé entre entités, G5 SECU-06 MEDIUM 2). Le prev_digest est celui de l'ancre verrouillée : deux écrivains ne
    # peuvent pas le partager, et il est toujours la dernière version validée (fin de la fourche du lot 0).
    def write!(tenant, attributes)
      AuditEvent.transaction do
        anchor = AuditAnchor.locked_for(tenant)
        attributes = attributes.merge(prev_digest: anchor.last_digest)
        event = if tenant
          ActsAsTenant.with_tenant(tenant) { persist(attributes.merge(tenant: tenant)) }
        else
          CrossTenant::AuditTrail.write_global(attributes)
        end
        anchor!(anchor, tenant, event)
        event
      end
    end

    # Ancre hors table (ADR-0006) : compteur et dernière empreinte de la chaîne, dans la même transaction que
    # l'événement, plus une trace dans le journal applicatif (sans donnée personnelle) : une troncature de
    # audit_events laisse une ancre qui ne correspond plus.
    def anchor!(anchor, tenant, event)
      anchor.update!(events_count: anchor.events_count + 1, last_digest: event.digest)
      Rails.logger.info({ event: "audit.anchor", chain: tenant ? "tenant:#{tenant.id}" : "global",
                          count: anchor.events_count, digest: event.digest }.to_json)
    end

    # Instancie, scelle (digest) et enregistre ; appelé sous la portée voulue.
    def persist(attributes)
      event = AuditEvent.new(attributes)
      event.digest = event.computed_digest
      event.save!
      event
    end

    # Parcourt la chaîne d'une entité (ou la chaîne globale), recalcule chaque empreinte, puis compare la chaîne
    # à son ancre : une table vidée ou raccourcie (TRUNCATE, DROP + recréation) est signalée `truncated`.
    # Lecture cohérente (G5 SECU-06, LOW) : événements et ancre lus dans la même transaction, donc sur la même
    # photographie de la base (REPEATABLE READ) ; un écrivain concurrent ne fait plus signaler « truncated » à tort.
    def verify(tenant)
      AuditEvent.transaction { verify_snapshot(tenant) }
    end

    def verify_snapshot(tenant)
      events = CrossTenant::AuditTrail.events_for(tenant)
      result = { ok: true, count: events.size, broken_at: nil, truncated: false, anchored: 0 }
      prev = nil
      events.each do |event|
        return result.merge(ok: false, broken_at: event.id) if event.prev_digest != prev || event.digest != event.computed_digest

        prev = event.digest
      end
      anchor = AuditAnchor.find_by(tenant_id: tenant&.id)
      return result if anchor.nil?

      result[:anchored] = anchor.events_count
      result.merge!(ok: false, truncated: true) if anchor.events_count != events.size || anchor.last_digest != events.last&.digest
      result
    end

    # Sans acteur (job, tâche de fond, rappel) : « system », nommé à l'écran (« Système ») ; jamais un acteur vide
    # (contrôle d'Axionyx du 28/11 : « — » sur « Accès Wi-Fi émis », « Envoi mis en file »).
    def label_for(actor)
      case actor
      when nil, "" then "system"
      when User then actor.login
      when Kiosk then "kiosk:#{actor.public_id}"
      when ApiToken then "api_token:#{actor.name}"
      when VisitLink then "visit_link:#{actor.purpose}"
      when String then actor
      end
    end

    private_class_method :write!, :defer, :flush!
  end
end
