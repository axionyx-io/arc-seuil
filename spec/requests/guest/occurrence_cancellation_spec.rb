# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-06, VIS-08, V2-6, décision 1 d'Axionyx (19h50, M1 du contrôle du code).
# Visite récurrente : le visiteur qui annule UNE date par son lien reçoit le CANCEL de cette seule occurrence (même UID que
# la série, RECURRENCE-ID = son créneau d'origine), jamais celui de la série : il reste attendu aux autres dates, et son
# agenda les garde. Le .ics est relu avec la gemme icalendar, comme le ferait un agenda.
RSpec.describe "Annulation d'une occurrence d'une série par le visiteur (M1)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }

  before do
    map_groups!(acme)
    travel_to Time.zone.parse("2026-10-23 07:00")
  end

  after { travel_back }

  def deliver_all
    ActionMailer::Base.deliveries.clear
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).find_each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
    ActionMailer::Base.deliveries.dup
  end

  def series
    with_tenant(acme) do
      rule, = VisitRecurrence.parse({ freq: "weekly", until: "2026-11-30" }, Time.utc(2026, 11, 2, 9))
      host = create(:user, name: "David Favre")
      parent = create(:visit, site: site, visitor_type: visitor_type, host_user: host, scheduled_at: Time.utc(2026, 11, 2, 9), recurrence: rule)
      create(:visit_visitor, visit: parent, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      VisitRecurrence.extend!(parent)
      VisitRecurrence.series(parent).order(:scheduled_at).to_a
    end
  end

  def calendar(mail) = Icalendar::Calendar.parse(MeetingMime.calendar(Mail.new(mail.encoded)).decoded).sole

  it "annule la date choisie seulement : CANCEL avec RECURRENCE-ID, sans RRULE ; la série et les autres dates restent" do
    visits = series
    invitation = with_tenant(acme) { VisitorMailer.with(visit_visitor: visits[0].visit_visitors.sole).invitation.message }
    series_event = calendar(invitation).events.sole
    expect(series_event.rrule.first.frequency).to eq("WEEKLY") # l'invitation porte la série entière

    # La PREMIÈRE date : c'est la racine de la série (elle porte la règle), le cas où l'ancien code annulait toute la série.
    first = with_tenant(acme) { visits[0].visit_visitors.sole }
    token = with_tenant(acme) { VisitLink.issue!(visit: visits[0], visitor: first.visitor, purpose: "cancel") }.last
    post "/visit/#{token}/cancellation"
    expect(response).to have_http_status(:created)

    mail = deliver_all.find { |m| m.to == [ "marie@radium.example" ] }
    cal = calendar(mail)
    event = cal.events.sole
    expect(cal.ip_method).to eq("CANCEL")
    expect(event.uid.to_s).to eq(series_event.uid.to_s) # même UID que la série
    expect(event.recurrence_id.utc).to eq(Time.utc(2026, 11, 2, 9)) # cette date seulement
    expect([ event.rrule, event.status.to_s ]).to eq([ [], "CANCELLED" ]) # jamais la série
    with_tenant(acme) do
      expect(visits.map { |v| v.reload.status }).to eq(%w[cancelled expected expected expected expected])
      expect(visits.map { |v| v.visit_visitors.sole.status }).to eq(%w[cancelled expected expected expected expected])
    end
  end
end
