# frozen_string_literal: true

# Rappel automatique au visiteur la veille de sa visite (VIS-14), sous la portée de l'entité : sur chaque site de
# l'entité qui l'a activé (activé par défaut), à partir de l'heure réglée dans le FUSEAU DU SITE, un e-mail par
# participation encore attendue de demain, une seule fois (reminded_at, posé sous condition avant l'envoi : deux passes
# simultanées n'envoient jamais deux rappels). Une visite créée le jour même est rappelée aussi, à la première passe
# après sa création (audit neutre du 26/11 : l'ancienne exclusion n'était dite nulle part à l'écran et rendait le rappel
# indémontrable). Jamais pour une visite annulée ; une visite déplacée retrouve son rappel (VisitChange remet reminded_at
# à vide).
# Langue : celle de l'invitation de ce visiteur, sinon celle de l'entité. Quota des e-mails aux visiteurs respecté.
# Par SMS au lieu de l'e-mail si le visiteur l'a choisi pour cette visite (NOT-07).
module VisitReminder
  module_function

  def run!(now: Time.current)
    tenant = ActsAsTenant.current_tenant
    sent = 0
    SiteTenant.where(tenant_id: tenant.id).includes(:site).find_each do |site_tenant|
      settings = site_tenant.site_settings
      next unless settings.reminder_enabled

      local = now.in_time_zone(site_tenant.site.zone)
      next if local.strftime("%H:%M") < settings.reminder_at

      due(site_tenant.site, local).each { |participation| sent += 1 if remind!(participation, now, tenant) }
    end
    sent
  rescue Notifier::QuotaReached
    sent
  end

  def due(site, local)
    tomorrow = (local.to_date + 1).in_time_zone(site.zone).all_day
    VisitVisitor.joins(:visit).includes(:visitor, visit: %i[site host_user visitor_type])
                .where(status: "expected", reminded_at: nil)
                .where(visits: { site_id: site.id, status: "expected", scheduled_at: tomorrow })
  end

  def remind!(participation, now, tenant)
    sms = sms?(participation)
    return false if participation.visitor.email.blank? && !sms
    return false unless VisitVisitor.where(id: participation.id, reminded_at: nil).update_all(reminded_at: now) == 1 # rubocop:disable Rails/SkipsModelValidations

    return true if sms && remind_by_sms(participation, tenant)
    # Quota SMS atteint et pas d'adresse : rappel abandonné pour cette visite (une seule trace, revue du 13/11, LOW),
    # jamais un nouvel essai toutes les 15 minutes.
    return false if participation.visitor.email.blank?

    Notifier.email(mailer: "VisitorMailer", action: "reminder", to: participation.visitor.email, locale: locale_for(participation, tenant),
                   visit: participation.visit, params: { visit_visitor: participation })
    true
  rescue Notifier::QuotaReached
    release(participation)
    raise
  rescue StandardError => e
    # Revue vis14_rec09 (LOW) : un envoi qui lève (hors quota) ne perd pas le rappel (reprise à la passe suivante) et
    # n'interrompt pas la passe pour les autres participations. Journal sans donnée personnelle.
    Rails.logger.error({ event: "visit_reminder.failed", visit: participation.visit.public_id, error: e.class.name }.to_json)
    release(participation)
  end

  # Rappel par SMS au choix du visiteur (NOT-07) : participation avec le choix SMS et un numéro valide, jamais pour une
  # visite de groupe (règle de NOT-03). Le SMS remplace l'e-mail ; quota SMS atteint → e-mail si le visiteur en a un.
  def sms?(participation)
    participation.sms_reminders_consent? && !participation.visit.visitor_type.group_visit &&
      Seuil::Adapters.deliverable?(:sms, tenant: participation.tenant) && # sinon l'e-mail (jamais un SMS simulé en production)
      Seuil::Adapters::Sms::PhoneNumber.sendable(participation.sms_number, participation.tenant).present?
  end

  def remind_by_sms(participation, tenant)
    Notifier.sms(template: "sms.visit_reminder", to: participation.sms_number, locale: locale_for(participation, tenant),
                 visit: participation.visit, params: { visit_visitor: participation })
    true
  rescue Notifier::QuotaReached
    false
  end

  def release(participation)
    VisitVisitor.where(id: participation.id).update_all(reminded_at: nil) # rubocop:disable Rails/SkipsModelValidations
    false
  end

  def locale_for(participation, tenant)
    # ADM-13 : langue gardée sur la participation ; sinon (participation d'avant) celle de la dernière invitation.
    return participation.locale if VisitVisitor.supported_locale(participation.locale)

    # Destinataire chiffré (non déterministe) : comparé après lecture, parmi les invitations de cette seule visite.
    invitations = Notification.where(visit_id: participation.visit_id, template: "visitor_mailer.invitation").order(:id).to_a
    invitations.select { |notification| notification.recipient == participation.visitor.email }.last&.locale || tenant.default_locale
  end
end
