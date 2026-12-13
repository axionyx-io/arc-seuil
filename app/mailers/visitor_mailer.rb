# frozen_string_literal: true

# E-mail d'invitation au visiteur pré-annoncé (VIS-03, VIS-04, NOT-02) : QR d'arrivée (jeton signé :arrival, image
# en ligne), VRAI rendez-vous (partie text/calendar en ligne, MeetingMime ; V2-6 Axionyx 02/12), plans d'accès et de parking du site, règlements à lire (PDF dans la
# langue de l'invitation) et documentation sécurité selon le type. Contenu minimal (NOT-04) : ni motif, ni donnée
# d'un autre visiteur, ni détail d'un règlement signé.
class VisitorMailer < ApplicationMailer
  def invitation
    @visit_visitor = params[:visit_visitor]
    @visit = @visit_visitor.visit
    @visitor = @visit_visitor.visitor
    @site = @visit.site
    @tenant = @visit.tenant
    @when = date_and_time(@visit.scheduled_at.in_time_zone(@site.zone))
    @duration = duration_text
    @purpose = purpose_text
    attach_documents
    @sign_url = sign_url
    @cancel_url = cancel_url
    @questionnaire_url = questionnaire_url
    wallet_links
    @sms_url = sms_url # NOT-07
    # RGPD-03 : page PUBLIQUE de confidentialité de l'entité (UUID public, aucun jeton), dans la langue de l'invitation.
    # Installation interne (V2, Q7) : aucun lien public ; le TEXTE de confidentialité de l'entité est dans l'e-mail (décision 3
    # d'Axionyx, 19h50, RGPD-03), et se lit aussi à la tablette : version PUBLIÉE du site de la visite (décision 23h40 (4)).
    # Avec liens externes, le lien porte le site de la visite : la page montre la confidentialité PUBLIÉE de ce site (point 18).
    @privacy_url = @tenant.external_links? ? guest_privacy_url(@tenant, site: @visit.site.public_id, locale: I18n.locale) : nil
    @privacy_notice = @tenant.external_links? ? nil : (PrivacyNotice.published_text(@tenant, I18n.locale, site_tenant: @visit.site.site_tenant_for(@tenant)).presence || t("guest.privacy.default", tenant: @tenant.name))
    privacy_rich_email if @privacy_notice
    # P5 (V2 point 9) : la proposition des SMS ne parle du rappel de la veille que s'il y en aura un.
    @reminder_planned = ReminderStatus.planned?(@visit_visitor)
    # VIS-12 : le visiteur est informé que son nom paraîtra dans l'annonce intranet de la visite (option de l'entité).
    @intranet_names = @visit.announce && IntranetAnnouncements.names_published?(@visit)
    subject = customize("visitor_mailer.invitation", visit_values, t(".subject", tenant: @tenant.name, date: date))
    mail(to: @visitor.email, subject: subject)
    meeting!([ VisitCalendar.entry(@visit) ])
  end

  # Visite modifiée (VIS-08) : nouvelles date, heure et lieu, nouveau QR ; le MÊME rendez-vous est déplacé (même UID,
  # SEQUENCE incrémentée, V2-6).
  def updated
    prepare
    attachments.inline["qr.png"] = { mime_type: "image/png", content: QrImage.png(QrToken.arrival(@visit_visitor, origin: "invitation")) }
    # Liens réémis pour la nouvelle date (les précédents sont révoqués), relecture b19.
    @sign_url = sign_url
    @cancel_url = cancel_url
    wallet_links
    mail(to: @visitor.email, subject: customize("visitor_mailer.updated", visit_values, t(".subject", tenant: @tenant.name, date: date)))
    meeting!(calendar_entries)
  end

  # Visite déjà annoncée, modifiée, à confirmer de nouveau (VIS-08 × VIS-16, constat d'Axionyx cadré par Axionyx le
  # 28/11 20h06) : la nouvelle date est proposée, l'heure annoncée ne vaut plus, une confirmation suit. Ni QR ni agenda :
  # l'ancien QR est refusé à la borne tant que la visite n'est pas approuvée de nouveau (KioskAnnouncedArrival).
  def pending_change
    prepare
    # Ancienne heure en clair à côté de la nouvelle : langue du visiteur, fuseau du SITE, jour sans
    # zéro initial. Sans heure précédente (appel ancien), seule la nouvelle date est dite.
    previous = params[:previous_at].presence && Time.iso8601(params[:previous_at].to_s).in_time_zone(@site.zone)
    @previous_moment = previous && moment(previous)
    @new_moment = moment(@visit.scheduled_at.in_time_zone(@site.zone))
    mail(to: @visitor.email, subject: t(".subject", tenant: @tenant.name, date: date))
  end

  # Rappel la veille de la visite (VIS-14) : date, heure, lieu, hôte, QR d'arrivée ; liens de signature (si un règlement
  # reste à signer) et d'annulation réémis. Contenu minimal (NOT-04).
  def reminder
    prepare
    attachments.inline["qr.png"] = { mime_type: "image/png", content: QrImage.png(QrToken.arrival(@visit_visitor, origin: "invitation")) }
    @sign_url = sign_url
    @cancel_url = cancel_url
    @questionnaire_url = questionnaire_url
    @sms_url = sms_url # NOT-07
    mail(to: @visitor.email, subject: customize("visitor_mailer.reminder", visit_values, t(".subject", tenant: @tenant.name, date: date)))
  end

  # Visite annulée (VIS-08) : METHOD:CANCEL de même UID, SEQUENCE incrémentée ; le rendez-vous disparaît de l'agenda
  # (V2-6). Aussi quand le visiteur annule lui-même par son lien (Guest::CancellationsController).
  def cancelled
    prepare
    mail(to: @visitor.email, subject: customize("visitor_mailer.cancelled", visit_values, t(".subject", tenant: @tenant.name, date: date)))
    meeting!(calendar_entries(cancelled: true))
  end

  # Accès Wi-Fi invité à l'arrivée (NOT-03) : réseau, mot de passe, échéance et QR WIFI: (image en ligne). Contenu
  # minimal (NOT-04) : ni photo, ni règlement signé, ni donnée de la visite autre que le site.
  def wifi
    @credential = params[:wifi_credential]
    @check_in = @credential.check_in
    @visitor = @check_in.visitor
    @site = @check_in.site
    @tenant = @check_in.tenant
    # Échéance annoncée honnêtement (G5 PC2) : avec la phrase du jour (sans contrôleur), rien ne l'applique sur le
    # réseau, d'où « prévu pour la journée » ; un contrôleur réel applique l'heure de fin, annoncée telle quelle.
    zone_time = @credential.valid_until.in_time_zone(@site.zone)
    # Contrôleur simulé (instance de démonstration) : dit tel quel, l'identifiant n'ouvre aucun réseau réel.
    @simulated = @credential.adapter == "fake"
    @validity = if @credential.adapter == "daily_passphrase"
      t(".today", date: I18n.l(zone_time.to_date, format: :long))
    else
      t(".until", time: I18n.l(zone_time, format: :short))
    end
    attachments.inline["wifi.png"] = { mime_type: "image/png", content: QrImage.png(@credential.qr_payload) }
    values = { "visitor.first_name" => @visitor.first_name, "visitor.name" => @visitor.full_name, "host.name" => @check_in.visit.host_user&.name,
               "site.name" => @site.name, "tenant.name" => @tenant.name, "date" => I18n.l(zone_time.to_date, format: :long) }
    mail(to: @visitor.email, subject: customize("visitor_mailer.wifi", values, t(".subject", site: @site.name)))
  end

  private

  # Le message devient une demande (ou une annulation) de réunion : partie text/calendar EN LIGNE dans l'alternative, avec
  # tout le contenu de l'e-mail (texte, HTML) et le QR d'arrivée dans l'événement (MeetingMime, VisitCalendar.build).
  def meeting!(entries)
    qr = attachments["qr.png"]&.decoded
    ics = VisitCalendar.build(entries, attendee: @visitor&.email, description: message.text_part&.decoded,
                                       html: message.html_part&.decoded, qr: qr)
    MeetingMime.apply!(message, ics, VisitCalendar.method_for(entries))
  end

  # Durée prévue de la visite, dans la langue de l'e-mail (« 1 h 30 », « 45 min »).
  def duration_text
    hours, minutes = @visit.duration_min.to_i.divmod(60)
    return t("visitor_mailer.duration.minutes", m: minutes) if hours.zero?
    return t("visitor_mailer.duration.hours", h: hours) if minutes.zero?

    t("visitor_mailer.duration.hours_minutes", h: hours, m: format("%02d", minutes))
  end

  def prepare
    @visit_visitor = params[:visit_visitor]
    @visit = @visit_visitor.visit
    @visitor = @visit_visitor.visitor
    @site = @visit.site
    @tenant = @visit.tenant
    @when = date_and_time(@visit.scheduled_at.in_time_zone(@site.zone))
    @duration = duration_text
    @purpose = purpose_text
  end

  # V2 point 6b : motif de la visite seulement si l'entité l'a choisi (« Inclure le motif dans l'invitation », désactivé
  # par défaut : NOT-04) ; il passe alors aussi dans le rendez-vous, qui reprend le texte de l'e-mail.
  def purpose_text = (@visit.purpose.presence if @tenant.include_purpose)

  # Événements .ics décrits par VisitChange (série tronquée, nouvelle série, occurrence) ; à défaut, la visite seule.
  def calendar_entries(cancelled: false)
    list = Array(params[:calendar])
    return [ VisitCalendar.entry(@visit, cancelled: cancelled) ] if list.empty?

    list.map do |item|
      VisitCalendar::Entry.new(visit: Visit.find(item["id"]), form: item["form"].to_sym, cancelled: item["cancelled"] == true)
    end
  end

  # Date et heure liées (retouche d'Axionyx du 28/11 21h48) : « mercredi 2 décembre 2026 à 09h30 », « Mittwoch,
  # 2. Dezember 2026 um 09:30 Uhr », « Wednesday 2 December 2026 at 09:30 » ; jour sans zéro initial.
  def date_and_time(time)
    t("visitor_mailer.date_time.joined", day: I18n.l(time.to_date, format: t("visitor_mailer.date_time.day_format")),
                                         time: time.strftime(t("visitor_mailer.date_time.time_format")))
  end

  # « 2 décembre à 09h30 » / « 2. Dezember um 09:30 » / « 2 December at 09:30 ».
  def moment(time)
    t("visitor_mailer.pending_change.moment", day: I18n.l(time.to_date, format: t("visitor_mailer.pending_change.day_format")),
                                              time: time.strftime(t("visitor_mailer.pending_change.time_format")))
  end

  def date = I18n.l(@visit.scheduled_at.in_time_zone(@site.zone).to_date, format: :long).squish

  # Valeurs des variables des textes de l'entité (ADM-13).
  def visit_values
    { "visitor.first_name" => @visitor.first_name, "visitor.name" => @visitor.full_name, "host.name" => @visit.host_user&.name,
      "site.name" => @site.name, "tenant.name" => @tenant.name, "date" => @when }
  end

  # Pass Apple / Google Wallet (OPT-03) : liens signés, seulement si l'émetteur correspondant est configuré.
  def wallet_links
    token = WalletPass.link_token(@visit_visitor)
    @wallet_apple_url = token && WalletPass.apple_configured? ? guest_wallet_apple_url(token, locale: I18n.locale) : nil
    @wallet_google_url = token && WalletPass.google_configured? ? guest_wallet_google_url(token, locale: I18n.locale) : nil
    @wallet_preview_url = token && WalletPass.simulated? ? guest_wallet_preview_url(token, locale: I18n.locale) : nil # démonstration
  end

  # Liens signés du visiteur (VIS-05, VIS-08, VIS-13, NOT-07) : conditions, durée, usages et révocation du précédent
  # dans VisitorLinks, règle commune avec la fiche de visite du back-office.
  # SMS (NOT-07) : seulement si l'entité envoie vraiment des SMS (jamais une simulation en production), jamais pour une
  # visite de groupe ; annulation (VIS-08) et questionnaire (VIS-13) jusqu'à l'heure de la visite ; signature à l'avance
  # (VIS-05) jusqu'à la fin prévue + 24 h, seulement si un règlement reste à signer.
  def visitor_link(purpose)
    _link, token = VisitorLinks.issue!(@visit, @visitor, purpose, channel: "email", actor: "mailer")
    token && guest_link_url(token, locale: I18n.locale)
  end

  def sms_url = visitor_link("sms")
  def cancel_url = visitor_link("cancel")
  def questionnaire_url = visitor_link("questionnaire")
  # i18n-tasks-use t("visitor_mailer.invitation.sign")
  # i18n-tasks-use t("visitor_mailer.invitation.sign_link")
  # i18n-tasks-use t("visitor_mailer.invitation.tasks")
  # i18n-tasks-use t("visitor_mailer.invitation.tasks_link")
  # i18n-tasks-use t("visitor_mailer.invitation.sms")
  # i18n-tasks-use t("visitor_mailer.invitation.sms_wifi_only")
  def sign_url
    url = visitor_link("sign")
    # Ce que le lien « sign » propose : le règlement (VIS-05) ou, signature à l'avance coupée, les tâches seules (VIS-11).
    @sign_for_tasks = url.present? && !VisitorLinks.presign?(@visit, @visitor)
    url
  end

  def attach_documents
    attachments.inline["qr.png"] = { mime_type: "image/png", content: QrImage.png(QrToken.arrival(@visit_visitor, origin: "invitation")) }
    # i18n-tasks-use t("visitor_mailer.invitation.access_plan_file")
    # i18n-tasks-use t("visitor_mailer.invitation.parking_plan_file")
    custom = EmailTemplate.for("visitor_mailer.invitation", I18n.locale)
    Site::PLANS.each do |plan|
      next if custom && !custom.attach_plans

      file = @site.public_send(plan)
      attachments["#{t(".#{plan}_file")}#{File.extname(file.filename.to_s)}"] = { mime_type: file.content_type, content: file.download } if file.attached?
    end
    documents = @visit.visitor_type.invitation_documents(@site.site_tenant_for(@tenant))
    documents[:policies] = [] if custom && !custom.attach_policies # règlements « à lire » facultatifs (ADM-13)
    documents[:policies].each do |policy|
      pdf = PolicyPdf.new(policy, I18n.locale)
      attachments[pdf.filename] = { mime_type: "application/pdf", content: pdf.render }
    end
    safety = documents[:safety_document]
    attachments[safety.filename.to_s] = { mime_type: "application/pdf", content: safety.download } if safety
  end

  # Confidentialité en contenu riche (V2 point 15) dans l'invitation d'une installation interne : HTML d'e-mail
  # (EmailRenderer, styles en ligne) et images jointes en ligne (cid:) ; la partie texte garde @privacy_notice.
  def privacy_rich_email
    document, values = PrivacyNotice.published_document(@tenant, I18n.locale, site_tenant: @visit.site.site_tenant_for(@tenant))
    return unless document

    @privacy_html = RichText::Translations.email(document, values: values)
    attach_rich_images(document)
  end
end
