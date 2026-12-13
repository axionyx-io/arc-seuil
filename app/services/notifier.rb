# frozen_string_literal: true

# Notifications sortantes (NOT-*, INT-03) : une ligne `notifications` « queued » par envoi, puis remise en job
# par l'adaptateur de messagerie (NotificationDeliveryJob). À appeler après la transaction métier, sous la portée
# de l'entité ; jamais pendant un aperçu (garde ActiveJob, ADM-08).
module Notifier
  MAILERS = { "HostMailer" => %w[visitor_arrived visitor_overstay approval_requested visit_approved visit_refused visitor_cancelled], "VisitorMailer" => %w[invitation updated cancelled wifi reminder pending_change],
              "AdminMailer" => %w[directory_sync_aborted sso_changed scheduled_export rescue_locked two_factor_suspended two_factor_enrolled], "SecurityMailer" => %w[watchlist_alert],
              "ReceptionMailer" => %w[auto_departures],
              "ParcelMailer" => %w[parcel_received parcel_reminder],
              # Démonstration seulement (Sms::DemoEmail, DemoSms) : un SMS remis par e-mail.
              "DemoSmsMailer" => %w[sms] }.freeze
  # Plafond quotidien d'e-mails vers des visiteurs (invitations, mises à jour, annulations) par entité (relecture
  # b15/b19) : un compte compromis ne fait pas de notre domaine un relais de courrier.
  DAILY_VISITOR_EMAILS_MAX = 1000
  # Accès Wi-Fi par e-mail (NOT-03) : plafond distinct (G5 PC2), pour qu'une adresse saisie librement au kiosque ne
  # puisse pas épuiser le quota des invitations de l'entité.
  DAILY_WIFI_EMAILS_MAX = 500
  INVITATION_TEMPLATES = %w[visitor_mailer.invitation visitor_mailer.updated visitor_mailer.cancelled visitor_mailer.reminder].freeze
  # E-mails vers des visiteurs comptés dans DAILY_VISITOR_EMAILS_MAX : invitations, plus la copie par e-mail d'un SMS de
  # démonstration (DemoSms, L4 de la G5 : elle échappait au quota).
  VISITOR_QUOTA_TEMPLATES = (INVITATION_TEMPLATES + %w[demo_sms_mailer.sms]).freeze
  VISITOR_QUOTA_MAILERS = %w[VisitorMailer DemoSmsMailer].freeze
  QuotaReached = Class.new(StandardError)
  # SMS (NOT-07) : plafond quotidien par entité, tous gabarits confondus (un SMS coûte, et une passerelle n'est pas
  # un relais).
  DAILY_SMS_MAX = 300
  # Alerte d'évacuation : délai court par SMS (2 à 3 s, G5 du 13/11), la liste n'attend jamais une passerelle muette.
  EVACUATION_SMS_TIMEOUT = 3

  module_function

  def ensure_quota!(count = 1, kind: :invitation)
    raise QuotaReached unless quota_available?(count, kind: kind)
  end

  def quota_available?(count = 1, kind: :invitation)
    templates, max = kind == :wifi ? [ %w[visitor_mailer.wifi], DAILY_WIFI_EMAILS_MAX ] : [ VISITOR_QUOTA_TEMPLATES, DAILY_VISITOR_EMAILS_MAX ]
    Notification.where(template: templates, created_at: Time.current.all_day).count + count <= max
  end

  # `actor` : acteur du journal quand l'envoi n'a pas d'utilisateur courant (alerte de suspension : le compte suspendu).
  # `cc` : adresses en copie du MÊME message (V2 point 11, colis : accueil et délégué) ; une seule ligne, quota compté une
  # fois, l'adresse principale retirée de la copie.
  def email(mailer:, action:, to:, locale:, visit:, params:, actor: Current.actor, cc: [])
    raise ArgumentError, "gabarit inconnu" unless MAILERS.fetch(mailer, []).include?(action)

    ensure_quota!(kind: action == "wifi" ? :wifi : :invitation) if VISITOR_QUOTA_MAILERS.include?(mailer)

    template = "#{mailer.underscore}.#{action}"
    if to.blank?
      notification = Notification.create!(channel: "email", template: template, locale: locale, visit: visit, status: "failed",
                                          error: "destinataire sans adresse")
      Seuil::Audit.record("notification.failed", actor: actor || "mailer", subject: notification,
                                                 after: { "template" => template, "reason" => "no_recipient" })
      return notification
    end

    copies = Array(cc).compact_blank.map(&:to_s).uniq - [ to.to_s ]
    notification = Notification.create!(channel: "email", recipient: to, template: template, locale: locale, visit: visit, status: "queued",
                                        cc: copies.presence)
    # Acteur passé par l'appelant (alerte de suspension : le compte suspendu), sinon l'utilisateur courant ; sans l'un ni
    # l'autre (connexion en cours, job) : l'envoi d'e-mails, nommé « Envoi d'e-mails », jamais « Système » (garde, 28/11).
    Seuil::Audit.record("notification.queued", actor: actor || "mailer", subject: notification, after: { "template" => template })
    enqueue!(notification, template) { NotificationDeliveryJob.perform_later(notification, mailer, action, params) }
    notification
  end

  # Microsoft Teams (NOT-06, INT-10) : liste blanche (TeamsText), ligne `notifications` (canal « teams », destinataire =
  # adresse Microsoft 365 de l'utilisateur), remise en job (TeamsDeliveryJob). Aucun plafond : destinataires internes
  # de l'entité seulement.
  def teams(template:, user:, locale:, visit:, params:)
    raise ArgumentError, "gabarit Teams inconnu" unless TeamsText::TEMPLATES.include?(template)

    notification = Notification.create!(channel: "teams", recipient: user.email, template: template, locale: locale, visit: visit, status: "queued",
                                        simulated: simulated?(:teams))
    Seuil::Audit.record("notification.queued", actor: Current.actor || "teams", subject: notification, after: { "template" => template })
    enqueue!(notification, template) { TeamsDeliveryJob.perform_later(notification, params) }
    notification
  end

  # Mise en file refusée (base de la file indisponible, sérialisation) : la ligne passe « failed », journalisée, au
  # lieu de rester « queued » sans job à chaque reprise (revue review_13c7101, LOW) ; l'erreur remonte à l'appelant,
  # qui décide de la reprise. Trace aussi un envoi partiel (l'hôte prévenu, l'assistant non : sa ligne est « failed »).
  def enqueue!(notification, template)
    yield
  rescue StandardError => e
    begin
      notification.update!(status: "failed", error: "mise en file refusée")
      # SMS : le crédit réservé (SmsCredits) est rendu, rien n'est parti (revue 3b9141e, LOW) ; hors alerte d'évacuation.
      SmsCredits.release!(tenant: notification.tenant, day: notification.created_at.to_date) if notification.channel == "sms" && notification.template != "sms.evacuation"
      Seuil::Audit.record("notification.failed", subject: notification, after: { "template" => template, "reason" => "enqueue_failed" })
    rescue StandardError
      nil # la base elle-même est indisponible : l'erreur d'origine compte
    end
    raise e
  end

  # SMS (NOT-07, INT-12) : liste blanche des textes (SmsText), numéro ramené à E.164 avant d'écrire la ligne, remise en
  # job (SmsDeliveryJob). Anti-pompage (fraude IRSF, revue sécurité et G5 du 13/11), dans cet ordre, AVANT toute file :
  # 1. numéro absent ou invalide, ou indicatif hors de la liste permise (entité, sinon plateforme) → ligne « failed »
  #    sans numéro (motif no_recipient ou country_not_allowed), journalisée, rien n'est envoyé ;
  # 2. crédit RÉSERVÉ de façon atomique (SmsCredits) : plafond de l'entité (DAILY_SMS_MAX) puis plafond de TOUTE la
  #    plateforme ; refus = arrêt net (QuotaReached), journalisé (notification.failed, motif tenant_quota ou
  #    platform_quota). L'alerte d'évacuation (URG-07) n'y prend pas : sa réserve est sa liste figée de présents (un SMS
  #    par passage au plus, CrossTenant::Emergency), pour que les rappels et le Wi-Fi ne l'affament jamais.
  def sms_quota_available?
    SmsCredits.available?(tenant: ActsAsTenant.current_tenant)
  end

  # deliver_now : remise dans le job appelant (alerte d'évacuation, URG-07), sans attendre la file.
  def sms(template:, to:, locale:, visit:, params:, deliver_now: false)
    raise ArgumentError, "gabarit SMS inconnu" unless SmsText::TEMPLATES.include?(template)
    # L'alerte d'évacuation n'est émise que par la liste figée de CrossTenant::Emergency (remise immédiate).
    raise ArgumentError, "alerte d'évacuation hors de sa liste" if template == "sms.evacuation" && !deliver_now

    number = Seuil::Adapters::Sms::PhoneNumber.e164(to, default_country_code: Seuil.config.dig(:sms_gateway, :default_country_code))
    reason = if number.nil? then "no_recipient"
    elsif !Seuil::Adapters::Sms::PhoneNumber.country_allowed?(number, Seuil::Adapters::Sms::PhoneNumber.allowed_codes(ActsAsTenant.current_tenant))
      "country_not_allowed"
    end
    return refused_sms(template, locale, visit, reason) if reason

    reserve_sms_credit!(template) unless template == "sms.evacuation" # réserve propre de l'évacuation : sa liste figée
    notification = Notification.create!(channel: "sms", recipient: number, template: template, locale: locale, visit: visit, status: "queued",
                                        simulated: simulated?(:sms))
    Seuil::Audit.record("notification.queued", subject: notification, after: { "template" => template })
    # Délai court réservé à l'alerte d'évacuation (G5 du 13/11, LOW).
    options = template == "sms.evacuation" ? { timeout: EVACUATION_SMS_TIMEOUT } : {}
    deliver_now ? SmsDeliveryJob.perform_now(notification, params, options) : enqueue!(notification, template) { SmsDeliveryJob.perform_later(notification, params) }
    notification
  end

  # Remis à l'adaptateur factice (instance de démonstration seulement, Seuil::Adapters.simulation_refused?) : la ligne
  # le dit, pour que rien ne passe pour un vrai message (audit neutre du 26/11). Lu sur le réglage seul : aucun
  # adaptateur construit en plus (alerte d'évacuation, délai court).
  def simulated?(domain) = Seuil::Adapters.simulated_name?(Seuil::Adapters.name_for(domain, tenant: ActsAsTenant.current_tenant))

  def reserve_sms_credit!(template)
    SmsCredits.reserve!(tenant: ActsAsTenant.current_tenant)
  rescue SmsCredits::Refused => e
    Rails.logger.warn({ event: "sms.#{e.scope}_quota_reached", template: template }.to_json) if e.scope == :platform
    Seuil::Audit.record("notification.failed", after: { "template" => template, "reason" => "#{e.scope}_quota" })
    raise QuotaReached
  end

  def refused_sms(template, locale, visit, reason)
    error = { "no_recipient" => "numéro absent ou invalide", "country_not_allowed" => "country_not_allowed" }.fetch(reason)
    notification = Notification.create!(channel: "sms", template: template, locale: locale, visit: visit, status: "failed", error: error)
    Seuil::Audit.record("notification.failed", subject: notification, after: { "template" => template, "reason" => reason })
    Rails.logger.info({ event: "sms.refused", reason: reason, template: template }.to_json) # jamais le numéro
    notification
  end
end
