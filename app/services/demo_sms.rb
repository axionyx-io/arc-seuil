# frozen_string_literal: true

# SMS de l'instance de DÉMONSTRATION remis par e-mail (refonte visuelle 27/11, points 9 et 18 ; ordre d'Axionyx du 27/11
# 21h07 : « Alors tu remplaces le SMS par un mail pour la démo. » ; ADR-0028, addendum « Démonstration : SMS remplacé par
# un e-mail »). Appelé par Sms::DemoEmail, dans SmsDeliveryJob (jamais dans une requête) :
# 1. le texte du SMS est gardé, CHIFFRÉ, sur sa ligne `notifications` (aperçu de « Envois ») — en démonstration seulement ;
# 2. un e-mail qui porte le texte exact part TOUJOURS dans la boîte de démonstration (Notifier.email : tout e-mail SMTP de
#    la démonstration arrive dans son Mailpit interne), à l'adresse de la personne, sinon à la boîte réglée ;
# 3. EN PLUS, un vrai e-mail par l'API arc-notifications d'Axionyx (DemoSmsRelayJob), seulement si l'adresse de la personne
#    est dans la liste blanche (SEUIL_DEMO_SMS_EMAIL_ALLOWLIST), sous un plafond par jour réservé de façon atomique
#    (sms_credits, portée « demo_relay », comme SmsCredits, ADR-0028 §4). Aucune adresse hors liste n'atteint l'API.
# Le résultat du relais est un code court sur la ligne (notifications.demo_relay), jamais le jeton ni l'adresse en clair.
module DemoSms
  RELAY_SCOPE = :demo_relay
  # Codes du relais réel, affichés dans « Envois » (libellés FR/DE/EN) : liste fermée.
  RELAY_CODES = %w[quota not_listed no_email capped pending sending relayed failed_unconfigured failed_http failed_status failed_timeout
                   failed_network].freeze
  SUBJECT_TEXT = 50

  module_function

  def settings = Seuil.config[:demo_sms].to_h.symbolize_keys

  def deliver!(notification, body)
    email = person_email(notification)
    return quota_refused!(notification, body, email) unless Notifier.quota_available?

    relay = relay_decision(email)
    notification.update!(demo_body: body, demo_email: email, demo_relay: relay)
    begin
      Notifier.email(mailer: "DemoSmsMailer", action: "sms", to: email.presence || settings[:mailbox].presence || "sms-demo@demo.invalid",
                     locale: notification.locale, visit: notification.visit, params: { sms_notification: notification })
    rescue StandardError => e # la boîte de démonstration ne retient jamais un SMS (évacuation comprise)
      Rails.logger.warn({ event: "demo_sms.mailbox_failed", error: e.class.name }.to_json)
    end
    DemoSmsRelayJob.perform_later(notification) if relay == "pending"
    relay
  end

  # Adresse de la personne derrière le SMS : participant de la visite du SMS dont le numéro (accord SMS de la visite, sinon
  # profil) est le destinataire E.164 de la notification. Personne trouvée sans adresse, ou aucune : nil.
  # Quota d'e-mails visiteurs du jour atteint (Notifier::DAILY_VISITOR_EMAILS_MAX) : ni la copie
  # dans la boîte de démonstration ni le relais réel ne partent ; le texte reste pour l'aperçu de « Envois », la ligne dit
  # « quota », le refus est journalisé (jamais l'adresse).
  def quota_refused!(notification, body, email)
    notification.update!(demo_body: body, demo_email: email, demo_relay: "quota")
    Seuil::Audit.record("notification.failed", subject: notification, after: { "template" => "demo_sms_mailer.sms", "reason" => "visitor_quota" })
    Rails.logger.warn({ event: "demo_sms.visitor_quota_reached" }.to_json)
    "quota"
  end

  def person_email(notification)
    visit = notification.visit
    return nil if visit.nil? || notification.recipient.blank?

    code = Seuil.config.dig(:sms_gateway, :default_country_code)
    match = VisitVisitor.where(visit_id: visit.id).includes(:visitor).find do |vv|
      [ vv.sms_phone, vv.visitor&.phone ].compact_blank.any? { |raw| Seuil::Adapters::Sms::PhoneNumber.e164(raw, default_country_code: code) == notification.recipient }
    end
    match&.visitor&.email.presence&.strip&.downcase
  end

  def allowlisted?(email)
    email.present? && Array(settings[:allowlist]).map { |a| a.to_s.strip.downcase }.include?(email.to_s.strip.downcase)
  end

  # Décision AVANT toute file : hors liste ou sans adresse → jamais de relais ; plafond du jour réservé ici (atomique).
  def relay_decision(email)
    return "no_email" if email.blank?
    return "not_listed" unless allowlisted?(email)
    return "capped" unless reserve!

    "pending"
  end

  def reserve!(day: Time.current.to_date) = SmsCredits.take(RELAY_SCOPE, 0, settings[:daily_max].to_i, day)

  # Texte de l'e-mail de la boîte de démonstration (interne ; jamais le relais réel, voir relay_text) : phrase de démonstration, numéro prévu (masqué), heure dans
  # le fuseau du site, texte exact du SMS.
  def subject(notification)
    text = notification.demo_body.to_s.squish
    I18n.with_locale(notification.locale) do
      I18n.t("demo_sms.subject", text: text.length > SUBJECT_TEXT ? "#{text.first(SUBJECT_TEXT)}…" : text)
    end
  end

  # Relais RÉEL (API arc-notifications, vrai e-mail, L1 de la G5) : gabarit FIXE, jamais un texte
  # saisi par un compte (nom de l'entité ou du site, SSID, phrase Wi-Fi). Valeurs bornées seulement : type du SMS (liste
  # fermée), numéro masqué, heure dans le fuseau du site. Le texte exact reste dans la boîte de démonstration (interne) et
  # dans l'aperçu de « Envois ».
  RELAY_KINDS = { "sms.visit_reminder" => "visit_reminder", "sms.wifi" => "wifi", "sms.evacuation" => "evacuation" }.freeze

  def relay_kind(notification) = I18n.t("demo_sms.relay.templates.#{RELAY_KINDS.fetch(notification.template)}")

  def relay_subject(notification)
    I18n.with_locale(notification.locale) { I18n.t("demo_sms.subject", text: relay_kind(notification)) }
  end

  def relay_text(notification)
    zone = notification.visit&.site&.zone || Time.zone
    I18n.with_locale(notification.locale) do
      [ I18n.t("demo_sms.note"), I18n.t("demo_sms.recipient", number: masked_number(notification.recipient)),
        I18n.t("demo_sms.at", time: I18n.l(notification.created_at.in_time_zone(zone), format: :short), zone: zone.tzinfo.name),
        "", I18n.t("demo_sms.relay.kind", kind: relay_kind(notification)), I18n.t("demo_sms.relay.see_app") ].join("\n")
    end
  end

  def text(notification)
    zone = notification.visit&.site&.zone || Time.zone
    I18n.with_locale(notification.locale) do
      [ I18n.t("demo_sms.note"), I18n.t("demo_sms.recipient", number: masked_number(notification.recipient)),
        I18n.t("demo_sms.at", time: I18n.l(notification.created_at.in_time_zone(zone), format: :short), zone: zone.tzinfo.name),
        "", I18n.t("demo_sms.body"), notification.demo_body.to_s ].join("\n")
    end
  end

  # Indicatif et deux derniers chiffres (comme « Envois ») : jamais le numéro entier dans un e-mail (NOT-04).
  def masked_number(number)
    value = number.to_s
    value.match?(/\A\+[1-9][0-9]{6,14}\z/) ? "#{value.first(3)}•••#{value.last(2)}" : "—"
  end

  def masked_email(email)
    local, domain = email.to_s.split("@", 2)
    domain.present? ? "#{local.to_s.first(1)}•••@#{domain}" : nil
  end
end
