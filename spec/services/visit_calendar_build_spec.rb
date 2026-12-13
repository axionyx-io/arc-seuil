# frozen_string_literal: true

require "rails_helper"

# INT-07 (preuve consolidée du lot 2) : chaque .ics émis par Arc Seuil — invitation, mise à jour, annulation, série
# (RRULE) et occurrence d'une série (RECURRENCE-ID) — est analysé strictement (gem icalendar) et contrôlé contre les
# exigences de RFC 5545 / RFC 5546 (iTIP) : propriétés obligatoires, UTC, lignes CRLF de 75 octets au plus, UID
# stable, SEQUENCE croissante, METHOD cohérente.
RSpec.describe VisitCalendar, ".build" do # conformité RFC 5545
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège, bâtiment « B », accès quai de livraison n° 4 (porte vitrée à gauche)", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:start) { Time.find_zone("Europe/Zurich").parse("2026-10-05 10:00") }

  around { |example| travel_to(Time.zone.parse("2026-10-01 08:00")) { with_tenant(acme) { example.run } } }

  # wire: true pour le fichier tel que généré (CRLF exigés) ; une pièce jointe relue par la gem mail a ses fins de
  # ligne normalisées (le transport SMTP repose les CRLF), on y contrôle le pliage et l'analyse stricte.
  def parse!(ics, wire: true)
    if wire
      expect(ics).to end_with("\r\n")
      expect(ics.gsub("\r\n", "")).not_to include("\n") # aucun saut de ligne nu
    end
    expect(ics.split(/\r?\n/).map(&:bytesize).max).to be <= 75 # pliage des lignes longues (RFC 5545 §3.1)
    calendars = Icalendar::Parser.new(ics, true).parse # analyse stricte
    expect(calendars.size).to eq(1)
    calendars.first
  end

  def check_event!(event)
    expect(event.uid.to_s).to match(/\A[0-9a-f-]{36}@arc-seuil\z/)
    [ event.dtstamp, event.dtstart, event.dtend ].each { |time| expect(time.utc?).to be(true) }
    expect(event.dtend).to be > event.dtstart
    expect(event.sequence).to be >= 0
    expect(event.status.to_s).to be_in(%w[CONFIRMED CANCELLED])
    expect(event.summary.to_s).to be_present
  end

  def visit_with_visitor(**attributes)
    create(:visit, site: site, scheduled_at: start, **attributes).tap { |v| create(:visit_visitor, visit: v) }
  end

  it "rend une invitation simple conforme (VERSION, PRODID, METHOD:REQUEST, VEVENT complet)" do
    calendar = parse!(described_class.ics(visit_with_visitor))
    expect([ calendar.version.to_s, calendar.ip_method.to_s ]).to eq([ "2.0", "REQUEST" ])
    expect(calendar.prodid.to_s).to start_with("-//Arc Seuil//")
    expect(calendar.events.size).to eq(1)
    check_event!(calendar.events.first)
    expect(calendar.events.first.dtstart.to_time).to eq(start.utc)
    expect(calendar.events.first.location.to_s).to include("quai de livraison") # long texte replié puis relu intact
  end

  it "rend une série avec RRULE analysable et une occurrence avec RECURRENCE-ID, même UID" do
    rule, = VisitRecurrence.parse({ freq: "weekly", interval: 1, until: "2026-11-23", weekdays_only: false }, start)
    parent = visit_with_visitor(recurrence: rule)
    VisitRecurrence.extend!(parent)
    series = parse!(described_class.ics(parent))
    rrule = series.events.first.rrule.first
    expect([ rrule.frequency, rrule.interval ]).to eq([ "WEEKLY", 1 ])
    expect(rrule.until).to end_with("Z")
    occurrence = VisitRecurrence.series(parent).order(:scheduled_at).second
    single = parse!(described_class.ics(occurrence))
    expect(single.events.first.recurrence_id.to_time).to eq(occurrence.recurrence_at.utc)
    expect(single.events.first.uid).to eq(series.events.first.uid)
    check_event!(single.events.first)
  end

  it "rend la mise à jour et l'annulation envoyées par e-mail (même UID, SEQUENCE croissante, METHOD:CANCEL)" do
    visit = visit_with_visitor
    participation = visit.visit_visitors.first
    invitation = VisitorMailer.with(visit_visitor: participation).invitation.message.then { |m| MeetingMime.calendar(m) }
    first = parse!(invitation.decoded, wire: false).events.first
    VisitChange.new(visit: visit, actor: visit.host_user, context: nil, scope: "this").update!(scheduled_at: (start + 1.hour).iso8601)
    updated = VisitorMailer.with(visit_visitor: participation.reload).updated.message.then { |m| MeetingMime.calendar(m) }
    second = parse!(updated.decoded, wire: false).events.first
    VisitChange.new(visit: visit.reload, actor: visit.host_user, context: nil, scope: "this").cancel!
    cancelled_ics = VisitorMailer.with(visit_visitor: participation.reload).cancelled.message.then { |m| MeetingMime.calendar(m) }
    cancelled = parse!(cancelled_ics.decoded, wire: false)
    expect([ first.uid, second.uid, cancelled.events.first.uid ].uniq.size).to eq(1)
    expect(second.sequence).to be > first.sequence
    expect(cancelled.events.first.sequence).to be > second.sequence
    expect([ cancelled.ip_method.to_s, cancelled.events.first.status.to_s ]).to eq(%w[CANCEL CANCELLED])
  end
end
