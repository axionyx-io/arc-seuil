# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-09 (alerte à l'hôte si son visiteur n'a pas pointé sa sortie à l'heure prévue) : après la fin
# prévue plus la marge du site, une seule fois par passage, jamais pour un visiteur parti ou un site qui l'a désactivée ;
# e-mail à l'hôte sans nom dans l'objet (NOT-04), journalisé ; jamais pour un visiteur SANS rendez-vous (aucune heure
# prévue) ; pour une arrivée après la fin prévue, la fin prévue devient l'arrivée plus la durée (décisions du 13/11).
RSpec.describe OverstayAlert, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:host) { with_tenant(acme) { create(:role_assignment, user: create(:user, name: "David Favre", email: "d.favre@acme.example")).user } } # membre de l'entité

  # Visite pré-annoncée (créée par la réception, comme VisitBooking) ; `arrived` : heure d'arrivée réelle.
  def present(start:, minutes: 60, arrived: start)
    with_tenant(acme) do
      visit = create(:visit, site: site, host_user: host, scheduled_at: start, duration_min: minutes, status: "arrived",
                             created_by: host)
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: arrived)
    end
  end

  def run(now) = with_tenant(acme) { described_class.run!(now: now) }
  def alerts = with_tenant(acme) { Notification.where(template: "host_mailer.visitor_overstay").to_a }

  it "prévient l'hôte une fois, après la fin prévue plus 30 minutes, sans nom dans l'objet" do
    check_in = present(start: zone.local(2026, 11, 13, 9, 0)) # fin prévue 10:00
    expect(run(zone.local(2026, 11, 13, 10, 29))).to eq(0)
    expect(run(zone.local(2026, 11, 13, 10, 30))).to eq(1)
    expect(run(zone.local(2026, 11, 13, 11, 0))).to eq(0)
    expect(alerts.map(&:recipient)).to eq([ "d.favre@acme.example" ])
    mail = with_tenant(acme) { HostMailer.with(check_in: check_in).visitor_overstay.message }
    expect(mail.subject).not_to include("Curie")
    expect(mail.text_part.decoded).to include("Marie Curie", "10h00")
    expect(with_tenant(acme) { AuditEvent.where(action: "check_in.overstay_alerted").count }).to eq(1)
  end

  it "n'alerte pas pour un visiteur parti, ni sur un site qui l'a désactivée, et suit la marge réglée" do
    gone = present(start: zone.local(2026, 11, 13, 9, 0))
    with_tenant(acme) { gone.update!(left_at: zone.local(2026, 11, 13, 10, 5), departure_origin: "desk") }
    expect(run(zone.local(2026, 11, 13, 12, 0))).to eq(0)
    present(start: zone.local(2026, 11, 13, 9, 0))
    site.site_tenant_for(acme).update_settings!("overstay_margin_min" => 90)
    expect(run(zone.local(2026, 11, 13, 11, 0))).to eq(0)
    expect(run(zone.local(2026, 11, 13, 11, 30))).to eq(1)
    present(start: zone.local(2026, 11, 13, 9, 0))
    site.site_tenant_for(acme).update_settings!("overstay_alert" => false)
    expect(run(zone.local(2026, 11, 13, 18, 0))).to eq(0)
  end

  it "n'alerte jamais pour un visiteur sans rendez-vous, même présent 3 h après son arrivée ; un pré-annoncé, si" do
    arrival = zone.local(2026, 11, 13, 9, 0)
    walk_in = travel_to(arrival) do
      with_tenant(acme) do
        ArrivalRecorder.walk_in!(site: site, visitor: Visitor.new(first_name: "Lise", last_name: "Meitner"), host_user: host,
                                 visitor_type: create(:visitor_type), origin: "kiosk")
      end
    end
    expect(with_tenant(acme) { walk_in.visit.announced? }).to be(false)
    expect(run(arrival + 3.hours)).to eq(0)
    expect(with_tenant(acme) { walk_in.reload.overstay_alerted_at }).to be_nil
    announced = present(start: arrival) # contre-épreuve : même heure, pré-annoncé
    expect(run(arrival + 3.hours)).to eq(1)
    expect(with_tenant(acme) { announced.reload.overstay_alerted_at }).to be_present
  end

  it "pour une arrivée après la fin prévue, compte la durée prévue depuis l'arrivée, et le dit dans l'e-mail" do
    late = present(start: zone.local(2026, 11, 13, 9, 0), arrived: zone.local(2026, 11, 13, 11, 0)) # rendez-vous 9h-10h
    expect(run(zone.local(2026, 11, 13, 11, 5))).to eq(0) # plus d'alerte dans les 5 minutes suivant l'arrivée
    expect(run(zone.local(2026, 11, 13, 12, 29))).to eq(0)
    expect(run(zone.local(2026, 11, 13, 12, 30))).to eq(1) # 11h + 60 min + 30 min de marge
    expect(with_tenant(acme) { HostMailer.with(check_in: late).visitor_overstay.message.text_part.decoded }).to include("12h00")
  end

  # Revue vis14_rec09 (LOW) : un envoi qui lève ne perd pas l'alerte et n'interrompt pas la passe.
  it "garde l'alerte d'un envoi qui lève pour la passe suivante, et prévient les autres hôtes de la même passe" do
    failing = present(start: zone.local(2026, 11, 13, 9, 0))
    other = present(start: zone.local(2026, 11, 13, 9, 0))
    allow(Notifier).to receive(:email).and_wrap_original do |original, **options|
      raise IOError, "panne" if options.dig(:params, :check_in) == failing
      original.call(**options)
    end
    expect(run(zone.local(2026, 11, 13, 10, 30))).to eq(1)
    expect(with_tenant(acme) { [ failing.reload.overstay_alerted_at, other.reload.overstay_alerted_at.present? ] }).to eq([ nil, true ])
    allow(Notifier).to receive(:email).and_call_original
    expect(run(zone.local(2026, 11, 13, 10, 45))).to eq(1)
    expect(alerts.size).to eq(2)
    expect(with_tenant(acme) { AuditEvent.where(action: "check_in.overstay_alerted").count }).to eq(2)
  end

  # Revue review_13c7101 (LOW) : envoi partiel (hôte prévenu, mise en file refusée pour l'assistant) tracé, sans
  # « queued » orpheline ni nouvel envoi à l'hôte.
  it "trace l'envoi partiel : l'assistant dont la mise en file est refusée a sa ligne « failed », l'hôte n'est pas reprévenu" do
    present(start: zone.local(2026, 11, 13, 9, 0))
    allow(NotificationPreference).to receive(:arrival_emails).and_return(%w[d.favre@acme.example assistant@acme.example])
    allow(NotificationDeliveryJob).to receive(:perform_later).and_wrap_original do |original, notification, *rest|
      raise ActiveJob::EnqueueError, "file indisponible" if notification.recipient == "assistant@acme.example"
      original.call(notification, *rest)
    end
    expect(run(zone.local(2026, 11, 13, 10, 30))).to eq(1)
    expect(alerts.map { |n| [ n.recipient, n.status ] }).to contain_exactly([ "d.favre@acme.example", "queued" ], [ "assistant@acme.example", "failed" ])
    expect(with_tenant(acme) { AuditEvent.where(action: "notification.failed").sole.after_data }).to eq("template" => "host_mailer.visitor_overstay", "reason" => "enqueue_failed")
    expect(run(zone.local(2026, 11, 13, 10, 45))).to eq(0)
    expect(alerts.size).to eq(2)
  end
end
