# frozen_string_literal: true

# Invitations de réunion au format d'Outlook (INT-11, VIS-15) : structure d'un message réel d'Outlook pour Microsoft 365
# (multipart/alternative, text/calendar; method=…, VTIMEZONE « W. Europe Standard Time », X-MICROSOFT-*, ORGANIZER et
# ATTENDEE avec CN entre guillemets), anonymisée (Acme SA, adresses .example).
module OutlookInvitations
  def outlook_invitation(method: "REQUEST", uid: "040000008200E00074C5B7101A82E00800000000A0B1C2D3E4F5", sequence: 0,
                         start: "20261120T100000", finish: "20261120T113000", organizer: "d.favre@acme.example", from: organizer,
                         to: "visites@acme.example", subject: "Revue de projet avec Radium", auth: true, tzid: "W. Europe Standard Time",
                         attendees: [ [ "Marie Curie", "marie@radium.example" ], [ "Pierre Curie", "pierre@radium.example" ] ])
    lines = attendees.map do |name, email|
      %(ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION;RSVP=TRUE;CN="#{name}":mailto:#{email})
    end
    ics = <<~ICS.gsub("\n", "\r\n")
      BEGIN:VCALENDAR
      METHOD:#{method}
      PRODID:Microsoft Exchange Server 2010
      VERSION:2.0
      BEGIN:VTIMEZONE
      TZID:#{tzid}
      BEGIN:STANDARD
      DTSTART:16010101T030000
      TZOFFSETFROM:+0200
      TZOFFSETTO:+0100
      RRULE:FREQ=YEARLY;INTERVAL=1;BYDAY=-1SU;BYMONTH=10
      END:STANDARD
      BEGIN:DAYLIGHT
      DTSTART:16010101T020000
      TZOFFSETFROM:+0100
      TZOFFSETTO:+0200
      RRULE:FREQ=YEARLY;INTERVAL=1;BYDAY=-1SU;BYMONTH=3
      END:DAYLIGHT
      END:VTIMEZONE
      BEGIN:VEVENT
      ORGANIZER;CN="David Favre":mailto:#{organizer}
      #{lines.join("\n")}
      ATTENDEE;ROLE=OPT-PARTICIPANT;PARTSTAT=NEEDS-ACTION;RSVP=TRUE;CN=visites@acme.example:mailto:#{to}
      DESCRIPTION;LANGUAGE=fr-CH:Ordre du jour : point d'avancement.\\n
      UID:#{uid}
      SUMMARY;LANGUAGE=fr-CH:#{subject}
      DTSTART;TZID=#{tzid}:#{start}
      DTEND;TZID=#{tzid}:#{finish}
      CLASS:PUBLIC
      PRIORITY:5
      DTSTAMP:20261113T081500Z
      TRANSP:OPAQUE
      STATUS:#{method == 'CANCEL' ? 'CANCELLED' : 'CONFIRMED'}
      SEQUENCE:#{sequence}
      LOCATION;LANGUAGE=fr-CH:Salle Jura
      X-MICROSOFT-CDO-APPT-SEQUENCE:#{sequence}
      X-MICROSOFT-CDO-BUSYSTATUS:BUSY
      X-MICROSOFT-CDO-IMPORTANCE:1
      X-MICROSOFT-DISALLOW-COUNTER:FALSE
      X-MICROSOFT-LOCATIONS:[{"DisplayName":"Salle Jura","LocationAnnotation":"","LocationSource":0}]
      END:VEVENT
      END:VCALENDAR
    ICS
    auth_header = auth ? "Authentication-Results: mx.acme.example; dkim=pass header.d=acme.example; spf=pass smtp.mailfrom=acme.example; dmarc=pass header.from=acme.example\r\n" : ""
    <<~MAIL.gsub(/(?<!\r)\n/, "\r\n")
      #{auth_header}From: David Favre <#{from}>
      To: Visites <#{to}>
      Subject: #{subject}
      Date: Fri, 13 Nov 2026 09:15:00 +0100
      Message-ID: <#{SecureRandom.hex(8)}@AM0PR01MB1234.eurprd01.prod.exchangelabs.com>
      Content-Language: fr-CH
      MIME-Version: 1.0
      Content-Type: multipart/alternative; boundary="_000_AM0PR01_"

      --_000_AM0PR01_
      Content-Type: text/plain; charset="utf-8"
      Content-Transfer-Encoding: base64

      #{Base64.encode64("Ordre du jour : point d'avancement.")}
      --_000_AM0PR01_
      Content-Type: text/calendar; charset="utf-8"; method=#{method}
      Content-Transfer-Encoding: base64

      #{Base64.encode64(ics)}
      --_000_AM0PR01_--
    MAIL
  end
end

RSpec.configure { |config| config.include OutlookInvitations }

# authserv-id de « notre » serveur de réception dans les messages d'exemple (RFC 8601, revue d563ba9).
module OutlookInvitations
  AUTHSERV_ID = "mx.acme.example"

  def trust_authserv!(id = AUTHSERV_ID)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:invitations, :authserv_id).and_return(id)
  end
end
