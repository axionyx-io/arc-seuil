# frozen_string_literal: true

# Cycle de vie du badge temporaire (REC-05, REC-06), sous la portée de l'entité du passage :
# - émission automatique à l'arrivée si le site a le contrôle d'accès actif et si le type de visiteur porte un profil
#   d'accès (Q-L2-5 ; jamais pour un groupe de plusieurs personnes : un seul badge ne doit pas ouvrir à tous), ou
#   manuelle par la réception (profil du type, sinon profil du bâtiment, Q-L2-14) ;
# - retrait au départ, à l'échéance (fin prévue + marge du site, au plus 23 h 59 du jour, heure du site, Q-L2-6), ou
#   à la demande ;
# - tout appel au contrôle d'accès part en job (BadgeSyncJob), jamais dans la requête de l'arrivée ; un échec passe
#   le badge en « failed » et la file de reprise relance (1, 2, 4… 60 min) ; une émission en échec depuis 24 h est
#   abandonnée et signalée à la réception ; un retrait en échec n'est JAMAIS abandonné (relance horaire, alerte dès le
#   premier échec, visible dans « Sur site » même après le départ du visiteur).
# Le journal ne porte ni nom ni identifiant de personne : profil, motif, système et nature de l'erreur seulement.
module BadgeLifecycle
  BACKOFF_MINUTES = [ 1, 2, 4, 8, 16, 32, 60 ].freeze
  GIVE_UP_AFTER = 24.hours
  # Un retrait qui échoue laisse un badge actif à un visiteur parti : alerte de la réception dès le premier échec
  # (30 min auparavant).
  REVOKE_ALERT_AFTER = 0.minutes

  module_function

  # Badge automatique à l'arrivée (ArrivalRecorder.after_arrival!) ; nil si rien n'est à émettre.
  def auto_issue!(check_in)
    return nil unless exos_mode?(check_in) # V2-13 : aucun badge Exos hors mode « exos » de l'entité, jamais de job
    visit = check_in.visit
    profile = visit.visitor_type.access_profile.presence
    return nil if profile.nil? || visit.participants_count > 1 || !access_control?(check_in)
    return nil if expired_validity?(check_in) # arrivée après la fin prévue : aucun badge déjà échu (audit neutre 26/11)

    issue!(check_in, profile: profile, trigger: "auto")
  end

  # Badge prévu pour ce passage (récapitulatif de la borne) : étiquette-badge imprimée pour ce
  # type, ou badge d'accès automatique attendu (mêmes conditions qu'auto_issue!, sans rien émettre). Ne lit jamais les
  # badges déjà créés : une personne de la liste de surveillance dont le badge est retenu reçoit la même réponse.
  def expected?(check_in)
    visit = check_in.visit
    return true if visit.visitor_type.print_label
    return true if BadgeNumber.enabled?(check_in.tenant) # V2-13 : badge numéroté remis par l'accueil
    return false unless exos_mode?(check_in)

    visit.visitor_type.access_profile.present? && visit.participants_count <= 1 && access_control?(check_in) &&
      !expired_validity?(check_in)
  end

  # Badge manuel (réception) ; relance une émission en échec ; lève ArgumentError si un badge actif existe déjà ou si
  # aucun profil n'est disponible.
  def issue!(check_in, profile: nil, trigger: "manual")
    raise ArgumentError, "mode badge" unless exos_mode?(check_in)
    raise ArgumentError, "passage terminé" unless check_in.left_at.nil?

    raise ArgumentError, "contrôle d'accès non relié" if unlinked?(check_in)
    raise ArgumentError, "validité échue" if expired_validity?(check_in)

    allowed = allowed_profiles(check_in)
    raise ArgumentError, "aucun profil d'accès" if allowed.empty?
    # Liste fermée (G5 PC2) : jamais un profil saisi librement (élévation au profil d'un employé).
    raise ArgumentError, "profil non autorisé" if profile.present? && !allowed.include?(profile)

    profile = profile.presence || allowed.first

    badge = Badge.transaction do
      existing = Badge.lock.where(check_in: check_in).order(:id).last
      if existing && existing.sync_state != "deactivated"
        raise ArgumentError, "badge déjà émis" unless existing.sync_state == "failed" && !existing.revoke_requested?

        existing.update!(next_attempt_at: Time.current, alerted_at: nil, failing_since: nil, attempts: 0)
        existing
      else
        Badge.create!(check_in: check_in, access_profile: profile, sync_state: "pending", valid_until: valid_until(check_in),
                      adapter: adapter_name(check_in))
      end
    end
    enqueue!(badge)
    Seuil::Audit.record("badge.requested", subject: check_in, after: { "profile" => badge.access_profile, "trigger" => trigger })
    badge
  end

  # Retrait (départ, échéance, réception). Un badge jamais émis est simplement clos.
  def request_revoke!(badge, reason:)
    enqueue = Badge.transaction do
      badge.lock!
      next false if badge.sync_state == "deactivated" || badge.revoke_requested?

      if badge.external_ref.blank?
        badge.update!(sync_state: "deactivated", revoke_requested_at: Time.current, revoke_reason: reason, deactivated_at: Time.current)
        false
      else
        # next_attempt_at = maintenant : si la mise en file se perd, le filet (BadgeExpiryJob) relance dans les 5 min.
        badge.update!(sync_state: "deactivating", revoke_requested_at: Time.current, revoke_reason: reason, attempts: 0,
                      failing_since: nil, alerted_at: nil, next_attempt_at: Time.current)
        true
      end
    end
    enqueue!(badge) if enqueue
    badge
  end

  # V2-13 : l'entité quitte le mode « exos » ; ses émissions en attente ou en échec,
  # JAMAIS émises (aucune référence côté contrôle d'accès), sont annulées sans appel au système, une ligne de journal par
  # passage (badge.cancelled, sans nom). Un badge déjà émis reste suivi : retrait au départ ou à l'échéance (BadgeExpiryJob).
  # À appeler dans la transaction du changement de réglage, sous la portée de l'entité.
  def cancel_pending_issuances!(reason:)
    now = Time.current
    Badge.lock.where(sync_state: %w[pending failed], external_ref: nil, revoke_requested_at: nil).includes(:check_in).find_each do |badge|
      badge.update!(sync_state: "deactivated", revoke_requested_at: now, revoke_reason: reason, deactivated_at: now, next_attempt_at: nil,
                    failing_since: nil, alerted_at: nil)
      Seuil::Audit.record("badge.cancelled", subject: badge.check_in, after: { "reason" => reason, "adapter" => badge.adapter })
    end
  end

  # Départ (ArrivalRecorder.after_departure!).
  def on_departure!(check_in)
    badge = Badge.where(check_in: check_in).order(:id).last
    request_revoke!(badge, reason: "departure") if badge
  end

  # Exécution par BadgeSyncJob : émet ou retire selon l'état ; ne relance rien si le travail est déjà fait.
  # Verrou de la ligne : deux jobs du même badge (relance différée et filet de BadgeExpiryJob) ne peuvent pas émettre
  # deux fois. La personne créée côté contrôle d'accès est consignée dans sa propre transaction (jamais recréée si
  # l'émission échoue ensuite). TOUTE erreur (pas seulement Base::Error) passe par failed!, HORS de la transaction
  # (G5 PC2) : consignée, auditée, relancée ; un interblocage MySQL est relancé tel quel (retry_on d'ApplicationJob).
  def sync!(badge, adapter: nil)
    error = nil
    begin
      adapter ||= adapter_for(badge)
      # Panne simulée de la démonstration (DemoOutage) : le contrôle d'accès SIMULÉ répond « injoignable ».
      raise Seuil::Adapters::AccessControl::Base::Unavailable, "panne simulée (démonstration)" if DemoOutage.access_control_down?(badge, adapter)
      badge.with_lock { ensure_person!(badge, adapter) if due_emission?(badge) }
      badge.with_lock do
        if badge.revoke_requested?
          revoke!(badge, adapter) if badge.external_ref.present? && badge.sync_state != "deactivated"
        elsif due_emission?(badge)
          emit!(badge, adapter)
        end
      end
    rescue ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout
      raise
    rescue StandardError => e
      error = e
    end
    # Consignation sous verrou : deux jobs en échec simultané ne perdent pas de tentative.
    badge.with_lock { failed!(badge, error) } if error
    badge
  end

  def due_emission?(badge)
    !badge.revoke_requested? && %w[pending failed].include?(badge.sync_state) &&
      (badge.next_attempt_at.nil? || badge.next_attempt_at <= Time.current)
  end

  def ensure_person!(badge, adapter)
    return if badge.person_ref.present?

    check_in = badge.check_in
    visitor = check_in.visitor
    person = adapter.create_person(first_name: visitor.first_name, last_name: visitor.last_name, company: check_in.shown_company)
    badge.update!(person_ref: person.external_ref)
  end

  def emit!(badge, adapter)
    ref = adapter.issue_badge(badge.person_ref, access_profile: badge.access_profile, valid_until: badge.valid_until)
    badge.update!(external_ref: ref.external_ref, issued_at: ref.issued_at || Time.current, sync_state: "issued", sync_error: nil,
                  attempts: 0, next_attempt_at: nil, failing_since: nil, alerted_at: nil)
    Seuil::Audit.record("badge.issued", subject: badge.check_in, after: { "profile" => badge.access_profile, "adapter" => badge.adapter })
    # Départ survenu pendant l'émission : retrait immédiat.
    request_revoke!(badge, reason: "departure") unless badge.check_in.reload.left_at.nil?
  end

  def revoke!(badge, adapter)
    adapter.revoke_badge(Seuil::Adapters::AccessControl::BadgeRef.new(external_ref: badge.external_ref, access_profile: badge.access_profile,
                                                                      issued_at: badge.issued_at, status: "active"))
    badge.update!(sync_state: "deactivated", deactivated_at: Time.current, sync_error: nil, next_attempt_at: nil,
                  failing_since: nil, alerted_at: nil)
    Seuil::Audit.record("badge.revoked", subject: badge.check_in, after: { "reason" => badge.revoke_reason, "adapter" => badge.adapter })
  end

  def failed!(badge, error)
    now = Time.current
    since = badge.failing_since || now
    attempts = badge.attempts + 1
    revoking = badge.revoke_requested?
    give_up = !revoking && now - since >= GIVE_UP_AFTER
    delay = BACKOFF_MINUTES.fetch(attempts - 1, BACKOFF_MINUTES.last).minutes
    badge.update!(sync_state: revoking ? "deactivating" : "failed", sync_error: error.class.name.demodulize, attempts: attempts,
                  failing_since: since, next_attempt_at: give_up ? nil : now + delay)
    alert = now - since >= (revoking ? REVOKE_ALERT_AFTER : GIVE_UP_AFTER) && badge.alerted_at.nil?
    badge.update!(alerted_at: now) if alert
    if attempts == 1 || alert
      Seuil::Audit.record("badge.failed", subject: badge.check_in,
                                          after: { "operation" => revoking ? "revoke" : "issue", "error" => badge.sync_error,
                                                   "attempts" => attempts, "alert" => alert })
    end
    enqueue!(badge, wait: delay) unless give_up
  end

  # Reprise immédiate de la file (démonstration, au rétablissement d'une panne simulée) : émissions en échec et retraits
  # en échec de l'entité courante, relancés maintenant au lieu d'attendre leur prochain essai. Rend leur nombre.
  def resume_now!
    badges = Badge.where(sync_state: "failed", revoke_requested_at: nil)
                  .or(Badge.where(sync_state: "deactivating").where.not(failing_since: nil)).to_a
    badges.each do |badge|
      badge.update!(next_attempt_at: Time.current)
      enqueue!(badge)
    end
    badges.size
  end

  # Mise en file après validation de la transaction englobante (le job relit l'état validé, G5 PC2) ; immédiate hors
  # transaction.
  def enqueue!(badge, wait: nil)
    ActiveRecord.after_all_transactions_commit { (wait ? BadgeSyncJob.set(wait: wait) : BadgeSyncJob).perform_later(badge) }
  end

  # Le système qui a émis le badge (badges.adapter), même si l'entité ou l'environnement a changé d'adaptateur depuis :
  # un retrait part toujours là où le badge existe (G5 PC2).
  def adapter_for(badge)
    name = badge.adapter.to_s.sub(/-(simulator|unverified)\z/, "")
    name.present? ? Seuil::Adapters.for(:access_control, name: name, tenant: badge.tenant) : Seuil::Adapters.for(:access_control, tenant: badge.tenant)
  end

  # Profils qu'un badge de ce passage peut porter : celui du type de visiteur, puis celui du bâtiment (Q-L2-14).
  def allowed_profiles(check_in)
    [ check_in.visit.visitor_type.access_profile.presence, settings(check_in).default_access_profile.presence ].compact.uniq
  end

  # Échéance déjà passée (fin prévue + marge, au plus 23 h 59 du jour) : un badge émis serait actif mais échu
  # (audit neutre du 26/11 : émis à 06:45 pour une visite finie la veille à 19:15).
  def expired_validity?(check_in) = valid_until(check_in) <= Time.current

  def valid_until(check_in)
    zone = check_in.site.zone
    planned = check_in.visit.ends_at + settings(check_in).badge_margin_min.minutes
    end_of_day = check_in.arrived_at.in_time_zone(zone).end_of_day.change(sec: 0)
    [ planned, end_of_day ].min
  end

  # Réglage « Badges » de l'entité du passage sur « exos » (V2-13). Un badge Exos déjà émis avant un changement de réglage
  # est toujours retiré au départ ou à échéance (on_departure!, BadgeExpiryJob) : jamais un badge laissé actif.
  def exos_mode?(check_in) = check_in.tenant.badge_mode == "exos"

  # Contrôle d'accès activé pour le site ET un système relié (jamais « none », défaut en production sans réglage).
  def access_control?(check_in)
    settings(check_in).access_control && !unlinked?(check_in)
  end

  def unlinked?(check_in)
    Seuil::Adapters.for(:access_control, tenant: check_in.tenant).unlinked?
  rescue ActiveRecord::ActiveRecordError
    raise # jamais une erreur de base avalée
  rescue StandardError
    false # mal configuré : traité comme relié, le job échoue et l'alerte part (G5 PC2)
  end

  def settings(check_in)
    check_in.site.site_tenant_for(check_in.tenant)&.site_settings || SiteSettings.new
  end

  # « fake », « exos », « exos-simulator » : le badge garde le système qui l'a émis (affiché « simulation » sinon réel).
  # Adaptateur mal configuré (URL absente, http://, mal formée) : le badge est créé quand même, en attente, avec le nom
  # configuré ; son job échoue alors, consigné, audité et relancé (failed!) au lieu de casser l'arrivée (G5 PC2).
  def adapter_name(check_in)
    Seuil::Adapters.for(:access_control, tenant: check_in.tenant).label
  rescue StandardError
    Seuil::Adapters.name_for(:access_control, tenant: check_in.tenant)
  end
end
