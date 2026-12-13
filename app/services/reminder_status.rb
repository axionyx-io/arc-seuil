# frozen_string_literal: true

# État du rappel de la veille d'UN visiteur (VIS-14, NOT-07 ; Seuil V2 point 9, Axionyx 02/12 : « on n'a pas reçu de SMS de
# rappel. Est-ce sûr que le système de rappel fonctionne ? »). Même règle que VisitReminder, dite en clair pour l'écran
# « Envois » et pour le texte des premiers messages (un message ne parle d'un rappel que s'il y en aura un, P5) :
# - « sent » : rappel parti (heure, canal : sms ou email) ;
# - « planned » : rappel prévu (heure : la veille à l'heure réglée du site, ou la prochaine passe), par SMS ou par e-mail ;
#   par e-mail, la raison pour laquelle ce n'est pas un SMS (pas d'accord SMS, visite de groupe, SMS non reliés, numéro) ;
# - « none » : aucun rappel, avec sa raison : visite du jour même (le rappel ne vise que les visites du LENDEMAIN),
#   heure passée, rappel coupé sur ce site, visite ou participation annulée, ni adresse ni SMS.
# Rien n'est envoyé ni écrit ici. Sous la portée de l'entité de la participation.
module ReminderStatus
  module_function

  TEMPLATES = { "visitor_mailer.reminder" => "email", "sms.visit_reminder" => "sms" }.freeze
  # VisitReminderJob : toutes les 15 minutes (config/recurring.yml).
  PASS_EVERY = 15.minutes

  def for(participation, now: Time.current)
    visit = participation.visit
    return sent(participation) if participation.reminded_at

    return none("cancelled") if participation.status == "cancelled" || visit.status == "cancelled"

    # Visite qui a eu lieu (ou visiteur absent) sans rappel : la VRAIE raison (jour même, heure passée, rappel coupé),
    # jamais « annulée » (contrôle du réel du 07/12, point 9) ; rien n'est plus « prévu ».
    took_place = %w[arrived left no_show].include?(participation.status) || %w[arrived left no_show].include?(visit.status)
    return none("cancelled") unless took_place || (participation.status == "expected" && visit.status == "expected")

    site = visit.site
    settings = site.site_tenant_for(visit.tenant)&.site_settings
    return none("disabled") unless settings&.reminder_enabled

    zone = site.zone
    visit_day = visit.scheduled_at.in_time_zone(zone).to_date
    created_day = participation.created_at.in_time_zone(zone).to_date
    return none("same_day") if visit_day <= created_day

    local_now = now.in_time_zone(zone)
    return none("too_late") if took_place || visit_day <= local_now.to_date

    hour, minute = settings.reminder_at.split(":").map(&:to_i)
    due_at = (visit_day - 1).in_time_zone(zone).change(hour: hour, min: minute)
    at = next_pass([ due_at, now ].max)
    # tm-m1 (revue de code ee67665f) : passe suivante le JOUR de la visite (lu après la dernière passe de la veille) :
    # VisitReminder ne rappelle que les visites du lendemain, rien ne partira.
    return none("too_late") if at.in_time_zone(zone).to_date >= visit_day
    channel = VisitReminder.sms?(participation) ? "sms" : "email"
    return none("no_address") if channel == "email" && participation.visitor.email.blank?

    { state: "planned", at: at, channel: channel, sms_reason: channel == "sms" ? nil : sms_reason(participation) }
  end

  # Heure de la passe de VisitReminderJob qui enverra le rappel : le premier quart d'heure plein à partir de `time`
  # (« every 15 minutes » de Solid Queue = minutes 0, 15, 30, 45). Jamais l'heure de lecture (relecture2 08/12 21h46 :
  # « prévu le 08/12 21:35 » pour un rappel parti à 21:45). Calculé sur l'heure absolue : tous les fuseaux des sites
  # sont décalés d'un multiple du quart d'heure, la passe tombe donc aussi sur un quart d'heure local.
  def next_pass(time)
    step = PASS_EVERY.to_i
    Time.zone.at(((time.to_i + step - 1) / step) * step).in_time_zone(time.time_zone)
  end

  # Un rappel est-il encore à venir pour ce visiteur (texte des messages, P5) ?
  def planned?(participation) = self.for(participation)[:state] == "planned"

  def none(reason) = { state: "none", reason: reason }

  def sent(participation)
    row = Notification.where(visit_id: participation.visit_id, template: TEMPLATES.keys)
                      .where(created_at: (participation.reminded_at - 1.minute)..)
                      .order(:id).to_a
                      .find { |notification| [ participation.visitor.email, Seuil::Adapters::Sms::PhoneNumber.sendable(participation.sms_number, participation.tenant) ].compact.include?(notification.recipient) }
    { state: "sent", at: row&.sent_at || participation.reminded_at, channel: row ? TEMPLATES.fetch(row.template) : nil, status: row&.status }
  end

  # Pourquoi le rappel part par e-mail et non par SMS.
  def sms_reason(participation)
    return "no_sms_consent" unless participation.sms_reminders_consent?
    return "group" if participation.visit.visitor_type.group_visit
    return "sms_unavailable" unless Seuil::Adapters.deliverable?(:sms, tenant: participation.tenant)

    "no_number"
  end
end
