# frozen_string_literal: true

require "icalendar"
require "mail" # chargée à la demande par Action Mailer : le job de relève peut lire avant tout envoi

# Lecture d'une invitation de réunion reçue par e-mail (INT-11, VIS-15) : message MIME (2 Mo au plus), partie
# text/calendar ou pièce jointe .ics, premier VEVENT. Rend l'organisateur, l'UID, la SEQUENCE, la méthode (REQUEST ou
# CANCEL), le début (UTC) et la durée, l'objet, le lieu et les participants. Outlook écrit ses fuseaux sous leur nom
# Windows (« W. Europe Standard Time ») : convertis par WINDOWS_ZONES (table CLDR, zones d'Europe et les plus courantes) ;
# un fuseau inconnu donne un début vide, que l'hôte saisit à la confirmation. Authentification de l'expéditeur : en-tête
# Authentication-Results du serveur de réception (dkim=pass et dmarc=pass ou spf=pass pour le domaine de From) ; elle est
# notée, jamais suffisante : l'hôte confirme toujours.
module InvitationParser
  MAX_BYTES = 2 * 1024 * 1024
  MAX_ATTENDEES = 50
  Invalid = Class.new(StandardError)
  Parsed = Data.define(:method, :uid, :sequence, :starts_at, :duration_min, :subject, :location, :organizer, :attendees, :from,
                       :to, :message_id, :authenticated)
  WINDOWS_ZONES = {
    "W. Europe Standard Time" => "Europe/Zurich", "Romance Standard Time" => "Europe/Paris",
    "Central Europe Standard Time" => "Europe/Budapest", "Central European Standard Time" => "Europe/Warsaw",
    "GMT Standard Time" => "Europe/London", "Greenwich Standard Time" => "Atlantic/Reykjavik", "UTC" => "Etc/UTC",
    "E. Europe Standard Time" => "Europe/Chisinau", "FLE Standard Time" => "Europe/Kiev", "GTB Standard Time" => "Europe/Bucharest",
    "Eastern Standard Time" => "America/New_York", "Central Standard Time" => "America/Chicago",
    "Pacific Standard Time" => "America/Los_Angeles", "Tokyo Standard Time" => "Asia/Tokyo",
    "China Standard Time" => "Asia/Shanghai", "India Standard Time" => "Asia/Kolkata"
  }.freeze

  module_function

  def parse(raw)
    raise Invalid, "too_large" if raw.to_s.bytesize > MAX_BYTES

    mail = Mail.new(raw.to_s)
    calendar = Icalendar::Calendar.parse(calendar_part(mail)).first || raise(Invalid, "no_calendar")
    event = calendar.events.first || raise(Invalid, "no_event")
    method = calendar.ip_method.to_s.upcase
    raise Invalid, "method" unless %w[REQUEST CANCEL].include?(method)

    starts_at = utc(event.dtstart)
    ends_at = utc(event.dtend)
    Parsed.new(method: method, uid: event.uid.to_s.presence || raise(Invalid, "no_uid"), sequence: event.sequence.to_i,
               starts_at: starts_at, duration_min: starts_at && ends_at && ends_at > starts_at ? ((ends_at - starts_at) / 60).round.clamp(5, 1440) : nil,
               subject: event.summary.to_s.strip.first(200).presence, location: event.location.to_s.strip.first(200).presence,
               organizer: address(event.organizer), attendees: attendees(event), from: Array(mail.from).first.to_s.downcase,
               to: Array(mail.to).map { |a| a.to_s.downcase }, message_id: mail.message_id.to_s, authenticated: authenticated?(mail))
  rescue Mail::Field::ParseError, ArgumentError, NoMethodError => e
    raise Invalid, "unreadable (#{e.class.name.demodulize})"
  end

  def calendar_part(mail)
    parts = mail.multipart? ? mail.all_parts : [ mail ]
    part = parts.find { |p| p.mime_type == "text/calendar" } || parts.find { |p| p.filename.to_s.downcase.end_with?(".ics") }
    raise Invalid, "no_calendar" if part.nil?

    part.decoded.to_s.force_encoding("UTF-8").scrub
  end

  def address(value)
    value.to_s.sub(/\Amailto:/i, "").strip.downcase.presence
  end

  def attendees(event)
    Array(event.attendee).first(MAX_ATTENDEES).filter_map do |attendee|
      email = address(attendee)
      next unless email&.match?(URI::MailTo::EMAIL_REGEXP)

      { "name" => Array(attendee.ical_params["cn"]).first.to_s.delete('"').strip.first(120).presence, "email" => email }
    end
  end

  # Heure UTC d'un DTSTART/DTEND : UTC (Z), fuseau IANA, ou fuseau Windows d'Outlook ; heure flottante ou fuseau inconnu
  # → nil (l'hôte la saisit).
  def utc(value)
    return nil if value.nil? || !value.respond_to?(:hour)

    tzid = Array(value.ical_params["tzid"]).first.to_s
    if tzid.empty?
      return nil unless value.respond_to?(:value_ical) && value.value_ical.to_s.end_with?("Z")

      return Time.utc(value.year, value.month, value.day, value.hour, value.min, value.sec)
    end

    zone = ActiveSupport::TimeZone[WINDOWS_ZONES.fetch(tzid, tzid)]
    return nil if zone.nil?

    zone.local(value.year, value.month, value.day, value.hour, value.min, value.sec).utc
  end

  # Expéditeur authentifié par le serveur de réception (Authentication-Results, RFC 8601) pour le domaine de From.
  # RFC 8601 : seul l'en-tête Authentication-Results posé par NOTRE serveur de réception fait foi ; c'est le premier en
  # partant du haut (le dernier ajouté), et il porte notre authserv-id (réglage SEUIL_INVITATIONS_AUTHSERV_ID). Tout
  # autre en-tête, écrit par l'expéditeur ou un relais, est ignoré ; sans réglage, jamais « authentifié » (revue d563ba9).
  def authenticated?(mail, authserv_id: Seuil.config.dig(:invitations, :authserv_id))
    expected = authserv_id.to_s.strip.downcase
    # Un seul expéditeur : un From à plusieurs adresses n'est jamais authentifié (revue 5d3c081, LOW).
    return false if Array(mail.from).size != 1

    domain = Array(mail.from).first.to_s.split("@").last.to_s.downcase
    return false if expected.empty? || domain.empty?

    first = mail.header.fields.find { |field| field.name.to_s.casecmp?("Authentication-Results") }
    serv, *results = first&.value.to_s.downcase.gsub(/\([^)]*\)/, " ").split(";")
    return false unless serv.to_s.split.first == expected

    # « Authentifié » = dmarc=pass pour le domaine EXACT de l'en-tête From (header.from), jamais SPF ou DKIM seuls ni un
    # domaine voisin (revue 4361564 : dkim=pass d'acme.ch.attaquant.example + spf=pass + dmarc=fail était accepté).
    results.any? do |result|
      method, *properties = result.split
      method == "dmarc=pass" && properties.any? { |property| property == "header.from=#{domain}" }
    end
  end
end
