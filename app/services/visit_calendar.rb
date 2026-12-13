# frozen_string_literal: true

require "icalendar"

# Invitation de calendrier (.ics, RFC 5545 / iTIP) d'une visite ou d'une série (VIS-03, VIS-06, VIS-08) : horaires en
# UTC, lieu = site, UID stable (identifiant public de la visite, ou de la racine pour une série), SEQUENCE propre à
# chaque événement. Deux formes :
#   - « série » (`:series`) : la racine avec sa règle (RRULE) et son créneau d'origine (DTSTART = recurrence_at) ;
#   - « occurrence » (`:instance`) : une visite seule, ou une occurrence d'une série désignée par RECURRENCE-ID = son
#     créneau d'origine, qui ne change pas quand elle est déplacée.
# Un même fichier peut porter plusieurs événements (troncature d'une série et nouvelle série, relecture b19).
module VisitCalendar
  Entry = Data.define(:visit, :form, :cancelled)

  module_function

  # Règle RFC 5545 de la série (VIS-06) : la date de fin couvre toute la journée locale de fin.
  def rrule(rule, visit)
    until_utc = Date.iso8601(rule["until"]).in_time_zone(visit.site.zone).end_of_day.utc.strftime("%Y%m%dT%H%M%SZ")
    days = rule["weekdays_only"] ? ";BYDAY=MO,TU,WE,TH,FR" : ""
    "FREQ=#{rule['freq'].upcase};INTERVAL=#{rule['interval']};UNTIL=#{until_utc}#{days}"
  end

  # Forme naturelle d'une visite : la série entière pour une racine qui porte une règle, sinon l'occurrence.
  def entry(visit, cancelled: false)
    Entry.new(visit: visit, form: visit.recurrence.present? ? :series : :instance, cancelled: cancelled)
  end

  def ics(visit, method: "REQUEST", locale: I18n.locale, attendee: nil)
    build([ entry(visit, cancelled: method == "CANCEL") ], locale: locale, attendee: attendee)
  end

  # METHOD:CANCEL si tous les événements sont annulés, sinon REQUEST.
  # attendee : adresse du visiteur destinataire (il la connaît déjà) ; l'organisateur est l'adresse d'envoi de l'instance
  # au nom de l'hôte, jamais l'adresse de l'hôte (NOT-04 ; audit neutre du 26/11 : « .ics sans ORGANIZER ni ATTENDEE »).
  #
  # Contenu du rendez-vous (V2-6, Axionyx 02/12 : « qu'il y a toutes les informations qu'on a dedans ») : `description` (texte
  # de l'e-mail, DESCRIPTION), `html` (HTML de l'e-mail, X-ALT-DESC;FMTTYPE=text/html) et `qr` (PNG du QR d'arrivée,
  # ATTACH en base64 : le QR reste DANS l'élément d'agenda, y compris en installation interne, G3).
  def build(entries, locale: I18n.locale, attendee: nil, description: nil, html: nil, qr: nil)
    calendar = Icalendar::Calendar.new
    calendar.prodid = "-//Arc Seuil//#{Seuil::VERSION}//FR"
    calendar.ip_method = method_for(entries)
    content = { description: description, html: html, qr: qr }
    entries.each { |e| calendar.add_event(event(e, locale, attendee, **content)) }
    calendar.to_ical
  end

  def method_for(entries) = entries.all?(&:cancelled) ? "CANCEL" : "REQUEST"

  def event(entry, locale, attendee = nil, description: nil, html: nil, qr: nil)
    visit = entry.visit
    root = visit.recurrence_parent || visit
    series_member = visit.recurrence_parent_id.present? || visit.recurrence.present?
    start = entry.form == :series ? (visit.recurrence_at || visit.scheduled_at) : visit.scheduled_at
    Icalendar::Event.new.tap do |event|
      event.uid = "#{root.public_id}@arc-seuil"
      event.sequence = visit.calendar_sequence
      event.dtstamp = utc(Time.current)
      event.dtstart = utc(start)
      event.dtend = utc(start + visit.duration_min.minutes)
      event.summary = I18n.t("visitor_mailer.calendar.summary", tenant: visit.tenant.name, host: visit.host_user.name, locale: locale)
      event.location = [ visit.site.name, visit.site.address ].compact_blank.join(", ")
      sender = Seuil.config[:mail_from].to_s[/[^<>\s]+@[^<>\s]+/]
      event.organizer = Icalendar::Values::CalAddress.new("mailto:#{sender}", cn: visit.host_user.name) if sender
      event.append_attendee(Icalendar::Values::CalAddress.new("mailto:#{attendee}", role: "REQ-PARTICIPANT")) if attendee.present?
      event.status = entry.cancelled ? "CANCELLED" : "CONFIRMED"
      event.rrule = rrule(visit.recurrence, visit) if entry.form == :series
      event.recurrence_id = utc(visit.recurrence_at || visit.scheduled_at) if entry.form == :instance && series_member
      event.description = description if description.present?
      event.append_custom_property("X-ALT-DESC", Icalendar::Values::Text.new(html, "FMTTYPE" => "text/html")) if html.present?
      if qr.present? && !entry.cancelled
        event.append_attach(Icalendar::Values::Binary.new(qr, "FMTTYPE" => "image/png", "ENCODING" => "BASE64", "VALUE" => "BINARY",
                                                               "X-FILENAME" => "qr.png"))
      end
    end
  end

  def utc(time) = Icalendar::Values::DateTime.new(time.utc, "tzid" => "UTC")
end
