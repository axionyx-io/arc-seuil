# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-14 (rappel automatique au visiteur la veille de la visite) : à l'heure réglée dans le
# fuseau du site, une fois par participation encore attendue, dans la langue de l'invitation, y compris pour une visite
# créée le jour même (audit neutre du 26/11, ROUGE : exclusion invisible à l'écran, ligne indémontrable) ; jamais pour une
# visite annulée, sans adresse ou sur un site qui l'a désactivé ; une visite déplacée retrouve son rappel.
RSpec.describe VisitReminder, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/London"] }
  let(:london) { create(:site, name: "Acme — Londres", time_zone: "Europe/London", tenants: [ acme ]) }
  let(:host) { with_tenant(acme) { create(:user, name: "David Favre") } }

  def invite(at:, created: zone.local(2026, 11, 10, 9, 0), status: "expected", email: "marie@radium.example")
    travel_to(created) do
      with_tenant(acme) do
        visit = create(:visit, site: london, host_user: host, scheduled_at: at, status: status)
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: email))
      end
    end
  end

  def run(now) = with_tenant(acme) { described_class.run!(now: now) }
  def reminders = with_tenant(acme) { Notification.where(template: "visitor_mailer.reminder").order(:id).to_a }

  it "envoie un rappel par participation de demain, à partir de l'heure réglée du site, une seule fois" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 30))
    invite(at: zone.local(2026, 11, 14, 10, 30)) # après-demain : pas encore
    expect(run(zone.local(2026, 11, 12, 16, 59))).to eq(0)
    expect(run(zone.local(2026, 11, 12, 17, 0))).to eq(1)
    expect(run(zone.local(2026, 11, 12, 17, 15))).to eq(0)
    expect(reminders.map(&:visit_id)).to eq([ participation.visit_id ])
    expect(with_tenant(acme) { participation.reload.reminded_at }).to eq(zone.local(2026, 11, 12, 17, 0))
  end

  it "suit le fuseau du site : 17 h à Londres, c'est 18 h à Zurich" do
    invite(at: zone.local(2026, 11, 13, 10, 30))
    zurich = ActiveSupport::TimeZone["Europe/Zurich"]
    expect(run(zurich.local(2026, 11, 12, 17, 30))).to eq(0)
    expect(run(zurich.local(2026, 11, 12, 18, 0))).to eq(1)
  end

  it "écrit dans la langue de l'invitation du visiteur" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 30))
    with_tenant(acme) do
      Notification.create!(channel: "email", template: "visitor_mailer.invitation", recipient: "marie@radium.example", locale: "de",
                           visit: participation.visit, status: "sent")
    end
    run(zone.local(2026, 11, 12, 18, 0))
    expect(reminders.sole.locale).to eq("de")
  end

  it "rappelle aussi une visite de demain créée le jour même, une fois l'heure réglée passée" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 30), created: zone.local(2026, 11, 12, 15, 0))
    expect(run(zone.local(2026, 11, 12, 17, 0))).to eq(1)
    expect(reminders.map(&:visit_id)).to eq([ participation.visit_id ])
    late = invite(at: zone.local(2026, 11, 13, 11, 0), created: zone.local(2026, 11, 12, 19, 0), email: "pierre@radium.example")
    expect(run(zone.local(2026, 11, 12, 19, 15))).to eq(1) # créée après l'heure du rappel : à la passe suivante
    expect(with_tenant(acme) { late.reload.reminded_at }).to eq(zone.local(2026, 11, 12, 19, 15))
  end

  it "n'envoie rien pour une visite annulée, sans adresse, ou sur un site qui a désactivé le rappel" do
    tomorrow = zone.local(2026, 11, 13, 10, 30)
    invite(at: tomorrow, status: "cancelled")
    invite(at: tomorrow, email: nil)
    expect(run(zone.local(2026, 11, 12, 18, 0))).to eq(0)
    london.site_tenant_for(acme).update_settings!("reminder_enabled" => false)
    invite(at: tomorrow)
    expect(run(zone.local(2026, 11, 12, 18, 0))).to eq(0)
  end

  it "rend son rappel à une visite déplacée à une autre date" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 30))
    run(zone.local(2026, 11, 12, 18, 0))
    travel_to(zone.local(2026, 11, 12, 18, 30)) do
      with_tenant(acme) { VisitChange.new(visit: participation.visit, actor: host, context: {}).update!("scheduled_at" => "2026-11-14T10:30") }
    end
    expect(with_tenant(acme) { participation.reload.reminded_at }).to be_nil
    expect(run(zone.local(2026, 11, 13, 18, 0))).to eq(1)
  end

  it "s'arrête au quota quotidien des e-mails aux visiteurs sans perdre le rappel" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 30))
    stub_const("Notifier::DAILY_VISITOR_EMAILS_MAX", 0)
    expect(run(zone.local(2026, 11, 12, 18, 0))).to eq(0)
    expect(with_tenant(acme) { participation.reload.reminded_at }).to be_nil
  end

  # Revue vis14_rec09 (LOW) : un envoi qui lève (hors quota) ne perd pas le rappel et n'interrompt pas la passe.
  it "garde le rappel d'un envoi qui lève pour la passe suivante, et rappelle les autres visiteurs de la même passe" do
    failing = invite(at: zone.local(2026, 11, 13, 10, 30))
    other = invite(at: zone.local(2026, 11, 13, 11, 30), email: "pierre@radium.example")
    allow(Notifier).to receive(:email).and_wrap_original do |original, **options|
      raise IOError, "panne" if options[:visit] == failing.visit
      original.call(**options)
    end
    expect(run(zone.local(2026, 11, 12, 18, 0))).to eq(1)
    expect(with_tenant(acme) { [ failing.reload.reminded_at, other.reload.reminded_at.present? ] }).to eq([ nil, true ])
    allow(Notifier).to receive(:email).and_call_original
    expect(run(zone.local(2026, 11, 12, 18, 15))).to eq(1)
    expect(reminders.map(&:visit_id)).to eq([ other.visit_id, failing.visit_id ])
  end
end
