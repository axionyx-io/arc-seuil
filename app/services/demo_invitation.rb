# frozen_string_literal: true

require "mail"

# Invitation Outlook SIMULÉE (VIS-15, INT-11), instance de démonstration seulement (audit neutre du 26/11 : « aucun moyen
# de déposer une invitation »). Le serveur fabrique lui-même un message au format d'Outlook (multipart/alternative,
# text/calendar; method=REQUEST) dont l'ORGANISATEUR est l'utilisateur connecté, puis le fait lire par la même chaîne que
# la boîte dédiée (InvitationParser, InboundInvitations.record!). Jamais de fichier fourni par le navigateur, jamais un
# autre organisateur ; sans en-tête Authentication-Results, la proposition est toujours « non authentifiée ».
module DemoInvitation
  MAX_GUESTS = 10
  class Invalid < StandardError; end

  module_function

  def submit!(user:, subject:, starts_at:, duration_min:, guests:, now: Time.current)
    raise Invalid, "starts_at" if starts_at.nil? || starts_at <= now || starts_at > now + 365.days
    raise Invalid, "duration_min" unless (15..600).cover?(duration_min.to_i)

    # Ni retour à la ligne ni séparateur iCalendar dans un nom ou l'objet (revue sécurité du 27/11, LOW 2 et 3 : une ligne
    # DTSTART ou un en-tête Authentication-Results injecté).
    clean = ->(text) { text.to_s.gsub(/[\r\n\t;:,"\\]/, " ").squeeze(" ").strip }
    subject = clean.(subject)
    guests = Array(guests).map { |g| { "name" => clean.(g["name"]).first(120), "email" => g["email"].to_s.strip.downcase } }
    raise Invalid, "subject" if subject.empty? || subject.length > 150
    raise Invalid, "guests" if guests.empty? || guests.size > MAX_GUESTS
    raise Invalid, "guests" unless guests.all? { |g| g["name"].present? && g["email"].match?(URI::MailTo::EMAIL_REGEXP) }

    mailbox = address
    raw = message(user: user, subject: subject.to_s.strip, starts_at: starts_at, duration_min: duration_min.to_i, guests: guests,
                  to: mailbox, now: now)
    InboundInvitations.record!(InvitationParser.parse(raw), user, mailbox, now)
  end

  # Adresse de la boîte dédiée réglée sur l'instance, sinon une adresse fictive de démonstration.
  def address = Seuil.config.dig(:invitations, :address).presence || "visites@demo.example"

  def message(user:, subject:, starts_at:, duration_min:, guests:, to:, now:)
    utc = ->(time) { time.utc.strftime("%Y%m%dT%H%M%SZ") }
    attendees = guests.map { |g| %(ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION;RSVP=TRUE;CN="#{g['name'].delete('"')}":mailto:#{g['email']}) }
    ics = [ "BEGIN:VCALENDAR", "METHOD:REQUEST", "PRODID:Arc Seuil (invitation simulee de demonstration)", "VERSION:2.0", "BEGIN:VEVENT",
            %(ORGANIZER;CN="#{user.name.to_s.delete('"')}":mailto:#{user.email}), *attendees, "UID:seuil-demo-#{SecureRandom.hex(16)}",
"SUMMARY:#{subject}", "DTSTART:#{utc.(starts_at)}", "DTEND:#{utc.(starts_at + duration_min.minutes)}",
            "DTSTAMP:#{utc.(now)}", "SEQUENCE:0", "STATUS:CONFIRMED", "END:VEVENT", "END:VCALENDAR" ].join("\r\n")
    mail = Mail.new
    mail.from = user.email
    mail.to = to
    mail.subject = subject
    mail.message_id = "<#{SecureRandom.hex(12)}@demo.seuil.invalid>"
    mail.text_part = Mail::Part.new { body "Invitation simulee (demonstration)." }
    mail.add_part(Mail::Part.new { content_type "text/calendar; charset=UTF-8; method=REQUEST"; body ics })
    mail.to_s
  end
end
