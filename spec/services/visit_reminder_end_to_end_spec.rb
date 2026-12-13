# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-14, NOT-07, INT-03, V2-9 (Axionyx 02/12 : « le SMS reçu fait mention de rappel. A contrôler si
# c'est parce que c'est le jour même, mais on n'a pas reçu de SMS de rappel. Est-ce sûr que le système de rappel
# fonctionne ? »).
# De bout en bout, horloge figée, sans rien simuler du rappel lui-même : visite créée la VEILLE, passage du VRAI job
# récurrent (VisitReminderJob) avant puis à l'heure réglée du site, SMS remis par l'adaptateur (factice de test) et lu.
# Puis les cas qui n'ont PAS de rappel : visite du jour même (cause de la constatation d'Axionyx), rappel coupé ; et le rappel
# par e-mail quand le visiteur n'a pas donné son accord SMS. L'écran « Envois » dit chaque fois ce qui se passe.
RSpec.describe "Rappel de la veille de bout en bout (V2-9)", :roles, type: :request do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:host) { with_tenant(acme) { create(:user, name: "David Favre") } }

  before { map_groups!(acme) }

  def invite(at:, created:, sms: true, email: "marie@radium.example")
    travel_to(created) do
      with_tenant(acme) do
        visit = create(:visit, site: site, host_user: host, scheduled_at: at)
        create(:visit_visitor, visit: visit, sms_opt_in: sms,
                               visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: email, phone: "+41791234567"))
      end
    end
  end

  # Le job récurrent tel que Solid Queue le lance, puis les remises (SMS et e-mail) qu'il a mises en file.
  def pass_at(time)
    travel_to(time) do
      VisitReminderJob.perform_now
      SolidQueue::Job.where(class_name: %w[SmsDeliveryJob NotificationDeliveryJob], finished_at: nil).find_each do |job|
        ActiveJob::Base.execute(job.arguments)
        job.update!(finished_at: Time.current)
      end
    end
  end

  def status_of(participation, at:) = travel_to(at) { with_tenant(acme) { ReminderStatus.for(participation.reload) } }

  def envois(at:)
    travel_to(at) do
      sign_in("b.keller")
      get "/app/admin/notifications", as: :json
      response.parsed_body["notifications"]
    end
  end

  it "visite créée la veille, accord SMS : prévu par SMS, rien à 16 h 59, SMS remis à 17 h (heure du site), dit « envoyé »" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 30), created: zone.local(2026, 11, 12, 9, 0))
    expect(status_of(participation, at: zone.local(2026, 11, 12, 9, 5))).to include(state: "planned", channel: "sms", at: zone.local(2026, 11, 12, 17, 0))
    pass_at(zone.local(2026, 11, 12, 16, 59))
    expect(Seuil::Adapters::Sms::Fake.deliveries).to eq([])
    pass_at(zone.local(2026, 11, 12, 17, 0))
    sms = Seuil::Adapters::Sms::Fake.deliveries.sole
    expect(sms).to include(to: "+41791234567")
    expect(sms[:body]).to include("Rappel", "demain", "Acme SA")
    expect(status_of(participation, at: zone.local(2026, 11, 12, 17, 5))).to include(state: "sent", channel: "sms")
    pass_at(zone.local(2026, 11, 12, 17, 15))
    expect(Seuil::Adapters::Sms::Fake.deliveries.size).to eq(1) # une seule fois
  end

  it "visite créée le JOUR MÊME pour le jour même : aucun rappel, par aucun canal, et la raison est dite" do
    participation = invite(at: zone.local(2026, 11, 12, 15, 0), created: zone.local(2026, 11, 12, 9, 0))
    with_tenant(acme) do
      Notification.create!(channel: "email", template: "visitor_mailer.invitation", recipient: "marie@radium.example", locale: "fr",
                           visit: participation.visit, status: "sent")
    end
    [ zone.local(2026, 11, 12, 9, 15), zone.local(2026, 11, 12, 17, 0), zone.local(2026, 11, 12, 23, 45) ].each { |time| pass_at(time) }
    expect(Seuil::Adapters::Sms::Fake.deliveries).to eq([])
    expect(with_tenant(acme) { Notification.where(template: %w[sms.visit_reminder visitor_mailer.reminder]).count }).to eq(0)
    expect(status_of(participation, at: zone.local(2026, 11, 12, 10, 0))).to eq(state: "none", reason: "same_day")
    row = envois(at: zone.local(2026, 11, 12, 10, 0)).find { |r| r["template"] == "visitor_mailer.invitation" }
    expect(row["reminder"]).to eq("state" => "none", "reason" => "same_day")
  end

  it "sans accord SMS : rappel par e-mail, et l'écran Envois dit pourquoi ce n'est pas un SMS" do
    participation = invite(at: zone.local(2026, 11, 13, 10, 30), created: zone.local(2026, 11, 12, 9, 0), sms: false)
    with_tenant(acme) do
      Notification.create!(channel: "email", template: "visitor_mailer.invitation", recipient: "marie@radium.example", locale: "fr",
                           visit: participation.visit, status: "sent")
    end
    row = envois(at: zone.local(2026, 11, 12, 9, 30)).find { |r| r["template"] == "visitor_mailer.invitation" }
    expect(row["reminder"]).to include("state" => "planned", "channel" => "email", "sms_reason" => "no_sms_consent")
    pass_at(zone.local(2026, 11, 12, 17, 0))
    expect(Seuil::Adapters::Sms::Fake.deliveries).to eq([])
    mail = ActionMailer::Base.deliveries.find { |m| m.to == [ "marie@radium.example" ] }
    expect(mail.subject).to include("Rappel")
    row = envois(at: zone.local(2026, 11, 12, 17, 5)).find { |r| r["template"] == "visitor_mailer.invitation" }
    expect(row["reminder"]).to include("state" => "sent", "channel" => "email")
  end

  it "rappel coupé sur le site : aucun rappel, raison « disabled »" do
    with_tenant(acme) do
      site_tenant = site.site_tenant_for(acme)
      site_tenant.update!(settings: site_tenant.site_settings.merge("reminder_enabled" => false).to_h)
    end
    participation = invite(at: zone.local(2026, 11, 13, 10, 30), created: zone.local(2026, 11, 12, 9, 0))
    pass_at(zone.local(2026, 11, 12, 17, 0))
    expect(Seuil::Adapters::Sms::Fake.deliveries).to eq([])
    expect(status_of(participation, at: zone.local(2026, 11, 12, 17, 5))).to eq(state: "none", reason: "disabled")
  end
end
