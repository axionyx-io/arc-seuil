# frozen_string_literal: true

# Écritures communes d'une arrivée et d'un départ, au kiosque comme au poste d'accueil (REC-04) : statuts de la
# visite et de la participation, passage (check_in) et son origine, journal d'audit. Extrait de KioskArrival,
# KioskAnnouncedArrival et KioskDeparture (lot 1) sans changer leur comportement. Appelé sous la portée de l'entité
# de la visite, dans la transaction de l'appelant ; `after_arrival!` / `after_departure!` déclenchent ensuite, hors
# transaction, les effets à l'extérieur (NOT-01 au lot 1 ; badge, Wi-Fi et étiquette au lot 2), toujours en job.
module ArrivalRecorder
  # Un passage est déjà ouvert pour cette fiche sur ce site (URG-01, REC-05 ; 28/11 20h35) : jamais un second passage,
  # un second badge ni un second effet extérieur. `check_in` : le passage en cours (pour l'accueil seulement ; la borne
  # répond un message neutre, sans heure ni détail).
  class AlreadyPresent < StandardError
    attr_reader :check_in

    def initialize(check_in)
      @check_in = check_in
      super("already_present")
    end
  end

  module_function

  LOCK_WAIT_SECONDS = 5

  class Busy < StandardError; end

  # Verrou nommé MySQL autour de « trouver ou créer la fiche, puis ouvrir le passage » d'un visiteur sans rendez-vous
  # (borne et accueil ; URG-01, REC-05, contrôle d'Axionyx du 28/11 21h11 : deux onglets de la même borne validés en
  # même temps créaient DEUX fiches, donc deux passages que l'index par fiche ne voyait pas). Clé : entité et nom
  # normalisé (empreinte SHA-256, jamais le nom en clair dans le nom du verrou) ; deux homonymes ne font qu'attendre
  # quelques millisecondes l'un l'autre. Le verrou est pris AVANT la transaction et rendu APRÈS sa validation : la
  # seconde requête retrouve alors la fiche créée par la première (Visitor.match_shared), puis le passage ouvert
  # (AlreadyPresent). Toujours rendu, même en erreur ; délai court (Busy au-delà). Choix motivé dans le commit : une
  # unicité en base sur l'identité est impossible (carnets personnels des hôtes, homonymes, doublons d'avant).
  # Les fils d'un même processus passent d'abord par un verrou Ruby de même clé : GET_LOCK est réentrant pour une même
  # session MySQL, et deux requêtes peuvent partager une connexion (specs système) ; entre processus, GET_LOCK tranche.
  IDENTITY_MUTEXES = Concurrent::Map.new

  def with_identity_lock(name_normalized)
    digest = Digest::SHA256.hexdigest("#{ActsAsTenant.current_tenant&.id}:#{name_normalized}")[0, 40]
    mutex = IDENTITY_MUTEXES.compute_if_absent(digest) { Mutex.new }
    raise Busy unless mutex.try_lock || wait_for(mutex)

    begin
      connection = ActiveRecord::Base.connection
      name = connection.quote("seuil_walkin_#{digest}")
      raise Busy unless connection.select_value("SELECT GET_LOCK(#{name}, #{LOCK_WAIT_SECONDS})").to_i == 1

      begin
        # Hors cache de requêtes (contrôle sur la pile :9100 du 28/11) : le rapprochement de la fiche avait déjà été lu
        # AVANT le verrou dans la même requête (consignes de sécurité, KIO-12) ; servi depuis le cache, il ignorait la
        # fiche que la requête précédente venait de créer.
        ActiveRecord::Base.uncached { yield }
      ensure
        connection.select_value("SELECT RELEASE_LOCK(#{name})")
      end
    ensure
      mutex.unlock
    end
  end

  def wait_for(mutex)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LOCK_WAIT_SECONDS
    until mutex.try_lock
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.01
    end
    true
  end

  # Garde de l'invariant « un passage ouvert par fiche et par site » (index unique index_check_ins_one_open en base) :
  # contrôle d'abord, pour un message clair ; l'index tranche les arrivées simultanées (RecordNotUnique → même refus).
  def ensure_absent!(visitor, site)
    return if visitor.new_record?

    current = ActiveRecord::Base.uncached { CheckIn.present.where(visitor_id: visitor.id, site_id: site.id).order(:arrived_at).first }
    raise AlreadyPresent, current if current
  end

  def open_check_in!(**attributes)
    CheckIn.create!(**attributes)
  rescue ActiveRecord::RecordNotUnique
    current = CheckIn.present.where(visitor_id: attributes[:visitor].id, site_id: attributes[:site].id).order(:arrived_at).first
    raise AlreadyPresent, current
  end

  # Participation attendue (pré-annonce) : la verrouille, refuse un second passage, puis enregistre l'arrivée.
  # Lève QrToken::Rejected("used") si elle n'est plus attendue.
  def announced!(visit_visitor, site:, origin:, kiosk: nil, audit: {}, journey_version: nil)
    visit_visitor.lock!
    raise QrToken::Rejected, "used" unless visit_visitor.status == "expected"
    # Tous les chemins d'une arrivée annoncée : jamais une visite encore à approuver (VIS-16, relecture du 27/11).
    raise QrToken::Rejected, "pending_approval" if visit_visitor.visit.reload.status == VisitApproval::STATUS

    ensure_absent!(visit_visitor.visitor, site)
    visit_visitor.update!(status: "arrived")
    visit_visitor.visit.update!(status: "arrived")
    check_in = open_check_in!(visit: visit_visitor.visit, visitor: visit_visitor.visitor, site: site, kiosk: kiosk,
                              arrived_at: Time.current, origin: origin, journey_version: journey_version)
    Seuil::Audit.record("check_in.arrived", subject: check_in,
                                            after: { "origin" => origin, "announced" => true,
                                                     "visitor_type" => visit_visitor.visit.visitor_type.key }.merge(audit))
    check_in
  end

  # Visiteur sans rendez-vous : visite « arrived » d'une heure à partir de maintenant, participation et passage.
  def walk_in!(site:, visitor:, host_user:, visitor_type:, origin:, kiosk: nil, answers: {}, participants: 1, audit: {},
               skipped_screens: [], journey_version: nil)
    ensure_absent!(visitor, site)
    visitor.save!
    now = Time.current
    # Langue du parcours à la borne gardée comme langue du visiteur : ses e-mails (accès Wi-Fi) la suivent (audit neutre
    # du 26/11 : en français après un parcours en anglais). Au poste d'accueil, la langue de l'interface n'est pas la sienne.
    locale = origin == "kiosk" && Tenant::SUPPORTED_LOCALES.include?(I18n.locale.to_s) ? I18n.locale.to_s : nil
    visit = Visit.create!(site: site, host_user: host_user, visitor_type: visitor_type, scheduled_at: now,
                          duration_min: 60, status: "arrived", participants_count: participants, invitation_locale: locale)
    VisitVisitor.create!(visit: visit, visitor: visitor, status: "arrived")
    Webhooks.emit_after_commit!("visit.created", visit) # INT-08 : la visite précède son check_in.arrived
    check_in = open_check_in!(visit: visit, visitor: visitor, site: site, kiosk: kiosk, arrived_at: now, origin: origin,
                              answers: answers, skipped_screens: skipped_screens.presence, journey_version: journey_version)
    # Écrans évités par le chemin du parcours (ADM-14, V2-14) : noms d'écran seulement, jamais la réponse qui les a sautés.
    after = { "origin" => origin, "visitor_type" => visitor_type.key, "announced" => false }
    after["skipped_screens"] = skipped_screens if skipped_screens.present?
    Seuil::Audit.record("check_in.arrived", subject: check_in, after: after.merge(audit))
    check_in
  end

  # Départ d'un passage ouvert (déjà verrouillé par l'appelant) : participation « left », visite « left » quand plus
  # personne n'est présent. Liste d'urgence (URG-01, audit du 16/11) : jamais une heure de départ antérieure au début
  # d'une évacuation ouverte sur le site (la personne en disparaîtrait) ; l'heure d'enregistrement est gardée à part.
  def depart!(check_in, origin:, audit: {}, at: Time.current)
    evacuation = CrossTenant::Emergency.ongoing(check_in.site)
    at = Time.current if evacuation && at < evacuation.started_at
    check_in.update!(left_at: at, departure_origin: origin, left_recorded_at: Time.current)
    participation = VisitVisitor.find_by(visit_id: check_in.visit_id, visitor_id: check_in.visitor_id)
    participation&.update!(status: "left")
    visit = check_in.visit
    visit.update!(status: "left") unless visit.check_ins.present.exists?
    Seuil::Audit.record("check_in.left", subject: check_in, after: { "origin" => origin }.merge(audit))
    check_in
  end

  # Après validation de l'arrivée : l'hôte est prévenu (NOT-01), la vue des présents est rafraîchie (REC-02), le badge
  # est demandé si le type et le site le prévoient (REC-05, en job).
  def after_arrival!(check_in)
    # Hôte et, s'il en a un, son assistant (NOT-05) ; l'hôte peut garder l'e-mail ou non (préférences). Le calcul des
    # destinataires est isolé lui aussi (revue NOT-05, LOW) : une erreur de lecture ne saute que l'avis, jamais la vue
    # des présents, le badge, le Wi-Fi ni l'étiquette.
    recipients = isolated(check_in, "notification.failed", "template" => "host_mailer.visitor_arrived") do
      NotificationPreference.arrival_emails(check_in.visit.host_user)
    end
    # Microsoft Teams (NOT-06, INT-10) : à qui l'a choisi dans « Mes notifications », en plus ou à la place de l'e-mail.
    teams_users = isolated(check_in, "notification.failed", "template" => "teams.visitor_arrived") do
      NotificationPreference.arrival_teams(check_in.visit.host_user)
    end
    # Trace « sans destinataire » seulement si personne n'est prévenu, ni par e-mail ni dans Teams.
    recipients = [ nil ] if recipients&.empty? && Array(teams_users).empty?
    Array(recipients).each do |email|
      isolated(check_in, "notification.failed", "template" => "host_mailer.visitor_arrived") do
        Notifier.email(mailer: "HostMailer", action: "visitor_arrived", to: email,
                       locale: check_in.tenant.default_locale, visit: check_in.visit, params: { check_in: check_in })
      end
    end
    Array(teams_users).each do |user|
      isolated(check_in, "notification.failed", "template" => "teams.visitor_arrived") do
        Notifier.teams(template: "teams.visitor_arrived", user: user, locale: check_in.tenant.default_locale, visit: check_in.visit,
                       params: { check_in: check_in })
      end
    end
    # ADM-16 : copie de l'avis aux destinataires de l'entrée (poste de garde, accueil de l'entrée), même contenu minimal.
    # Les entrées sont réglées par l'entité qui gère le bâtiment : sur un site partagé, la copie ne part que pour SES
    # visiteurs, jamais pour ceux d'une autre entité (isolation : leurs adresses ne sont pas les siennes).
    entrance_emails = check_in.site.managed_by?(check_in.tenant) ? check_in.site.entrance(check_in.entrance_key)&.dig("notify_emails") : nil
    Array(entrance_emails).uniq.each do |email|
      isolated(check_in, "notification.failed", "template" => "host_mailer.visitor_arrived") do
        Notifier.email(mailer: "HostMailer", action: "visitor_arrived", to: email, locale: check_in.tenant.default_locale,
                       visit: check_in.visit, params: { check_in: check_in })
      end
    end
    isolated(check_in, nil) { presence_changed!(check_in) }
    return if Current.preview?

    isolated(check_in, nil) { Webhooks.emit!("check_in.arrived", check_in) } # INT-08

    # Liste de surveillance (SEC-02) : contrôle discret à chaque arrivée, identique avec ou sans correspondance ; une
    # personne interdite retient le badge automatique et l'accès Wi-Fi jusqu'à la décision de la sécurité (Q-L3-2). Échec fermé (G5 PC1) :
    # si le contrôle échoue, le badge automatique n'est pas émis (la réception peut l'émettre à la main, journalisé).
    checked = isolated(check_in, nil) { WatchlistCheck.arrival!(check_in) }
    held = checked.nil? || WatchlistAlert.open.where(check_in: check_in, entry_kind: "banned").exists?
    isolated(check_in, "badge.failed", "operation" => "issue") { BadgeLifecycle.auto_issue!(check_in) } unless held
    # Accès Wi-Fi retenu comme le badge (audit neutre du 26/11) ; libéré si la sécurité lève l'alerte.
    isolated(check_in, "wifi.failed") { GuestWifi.after_arrival!(check_in) } unless held
    isolated(check_in, "label.failed") { print_label!(check_in) }
  end

  # Effet extérieur isolé (G5 de contrôle PC2) : l'arrivée est déjà enregistrée ; une erreur d'un effet (adaptateur
  # mal configuré, file indisponible…) ne casse ni la réponse au visiteur ni les autres effets ; elle est journalisée
  # (motif seulement) pour la réception et l'administrateur.
  # La trace elle-même est protégée : si l'audit échoue (verrou de chaîne, base), l'erreur est
  # seulement journalisée, l'arrivée n'est jamais cassée. Un retrait de badge qui échoue ici marque le badge en alerte
  # pour la réception (bandeau de « Sur site »), sans attendre le filet.
  def isolated(check_in, action, details = {})
    yield
  rescue StandardError => e
    Rails.logger.error({ event: action || "arrival.effect_failed", check_in: check_in.public_id, error: e.class.name }.to_json)
    begin
      Badge.where(check_in: check_in).where.not(sync_state: "deactivated").update_all(alerted_at: Time.current) if details["operation"] == "revoke" # rubocop:disable Rails/SkipsModelValidations
      Seuil::Audit.record(action, subject: check_in, after: details.merge("reason" => e.class.name.demodulize, "stage" => "arrival")) if action
    rescue StandardError => audit_error
      Rails.logger.error({ event: "arrival.audit_failed", check_in: check_in.public_id, error: audit_error.class.name }.to_json)
    end
    nil
  end

  # Étiquette automatique (REC-07) sur une imprimante de serveur ; avec l'impression par le navigateur (défaut, Q3),
  # le kiosque propose « Imprimer mon badge » et la réception réimprime depuis « Sur site ».
  def print_label!(check_in)
    return unless check_in.visit.visitor_type.print_label
    return if Seuil::Adapters.name_for(:printing, tenant: check_in.tenant) == "browser"

    LabelPrintJob.perform_later(check_in, "auto")
  end

  # Après validation du départ : badge retiré (REC-06), vue des présents rafraîchie (REC-02).
  def after_departure!(check_in)
    isolated(check_in, "badge.failed", "operation" => "revoke") { BadgeLifecycle.on_departure!(check_in) }
    isolated(check_in, "wifi.failed", "operation" => "revoke") { GuestWifi.after_departure!(check_in) }
    presence_changed!(check_in)
    isolated(check_in, nil) { Webhooks.emit!("check_in.left", check_in) } # INT-08
    check_in
  end

  # Signal sans contenu personnel ; jamais en aperçu (ADM-08, transaction annulée).
  def presence_changed!(check_in)
    PresenceChannel.changed!(check_in.site, check_in.tenant, host_user_id: check_in.visit.host_user_id) unless Current.preview?
  end
end
