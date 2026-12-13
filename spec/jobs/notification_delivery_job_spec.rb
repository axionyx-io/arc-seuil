# frozen_string_literal: true

require "rails_helper"

RSpec.describe NotificationDeliveryJob, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:check_in) do
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: site, host_user: create(:user, email: "hote@acme.example")), site: site) }
  end

  def queue = with_tenant(acme) { Notifier.email(mailer: "HostMailer", action: "visitor_arrived", to: "hote@acme.example", locale: "fr", visit: check_in.visit, params: { check_in: check_in }) }

  it "trace la notification, la remet par l'adaptateur de messagerie et la marque envoyée" do
    notification = queue
    expect(notification.status).to eq("queued")
    job = SolidQueue::Job.last
    expect { ActiveJob::Base.execute(job.arguments) }.to change(ActionMailer::Base.deliveries, :size).by(1)
    with_tenant(acme) do
      expect(notification.reload).to have_attributes(status: "sent", sent_at: be_present)
      expect(AuditEvent.pluck(:action)).to include("notification.queued", "notification.sent")
    end
  end

  it "marque l'échec si la messagerie reste indisponible, et un destinataire sans adresse" do
    notification = queue
    allow(Seuil::Adapters).to receive(:for).with(:messaging, tenant: anything).and_return(instance_double(Seuil::Adapters::Messaging::Smtp).tap do |adapter|
      allow(adapter).to receive(:deliver).and_raise(Seuil::Adapters::Messaging::Base::Unavailable, "smtp")
    end)
    with_tenant(acme) do
      # ActiveJob compte les essais par exception (exception_executions) : 13 exécutions du même job épuisent la relance
      # (≈ 23 h de relances, résilience P5).
      job = described_class.new(notification, "HostMailer", "visitor_arrived", { check_in: check_in })
      (described_class::RETRY_WAITS.size).times { job.perform_now }
      expect(notification.reload.status).to eq("queued")
      job.perform_now
      expect(notification.reload.status).to eq("failed")
      blank = Notifier.email(mailer: "HostMailer", action: "visitor_arrived", to: nil, locale: "fr", visit: check_in.visit, params: { check_in: check_in })
      expect(blank).to have_attributes(status: "failed", error: "destinataire sans adresse")
    end
  end

  it "identifiants refusés par le relais : relances espacées (1 h, 3 h, 6 h, 12 h), puis échec « misconfigured »" do
    notification = queue
    allow(Seuil::Adapters).to receive(:for).with(:messaging, tenant: anything).and_return(instance_double(Seuil::Adapters::Messaging::Smtp).tap do |adapter|
      allow(adapter).to receive(:deliver).and_raise(Seuil::Adapters::Messaging::Base::Misconfigured, "SMTP 535")
    end)
    with_tenant(acme) do
      job = described_class.new(notification, "HostMailer", "visitor_arrived", { check_in: check_in })
      job.perform_now
      retried = SolidQueue::Job.where(class_name: described_class.name).order(:id).last
      expect(retried.scheduled_at).to be_within(1.minute).of(1.hour.from_now)
      (described_class::AUTH_RETRY_WAITS.size - 1).times { job.perform_now }
      expect(notification.reload.status).to eq("queued")
      job.perform_now
      expect(notification.reload).to have_attributes(status: "failed", error: "Seuil::Adapters::Messaging::Base::Misconfigured")
      expect(AuditEvent.where(action: "notification.failed").order(:id).last.after_data).to eq("reason" => "misconfigured")
    end
  ensure
    SolidQueue::Job.delete_all
  end

  it "refuse un gabarit hors de la liste" do
    expect { Notifier.email(mailer: "Kernel", action: "exit", to: "x@y.example", locale: "fr", visit: nil, params: {}) }.to raise_error(ArgumentError)
  end

  it "marque l'échec, journalisé, sur une erreur qui n'est pas une indisponibilité (relecture b15)" do
    notification = queue
    allow(HostMailer).to receive(:with).and_raise(ActiveRecord::RecordNotFound)
    with_tenant(acme) do
      described_class.perform_now(notification, "HostMailer", "visitor_arrived", { check_in: check_in })
      expect(notification.reload).to have_attributes(status: "failed", error: "ActiveRecord::RecordNotFound")
      expect(AuditEvent.where(action: "notification.failed").count).to eq(1)
    end
  end

  # Revue d23dabe (LOW) : une alerte de dépassement de plus de 2 h et un message sur une visite finie ne partent plus.
  it "ne remet ni une alerte de dépassement de plus de 2 h, ni une invitation pour une visite déjà finie, journalisé" do
    with_tenant(acme) do
      overstay = Notification.create!(channel: "email", recipient: "hote@acme.example", template: "host_mailer.visitor_overstay",
                                      locale: "fr", visit: check_in.visit, status: "queued", created_at: 3.hours.ago)
      described_class.perform_now(overstay, "HostMailer", "visitor_overstay", { check_in: check_in })
      past = create(:visit, site: site, scheduled_at: 2.days.ago)
      invitation = Notification.create!(channel: "email", recipient: "lea@ex.example", template: "visitor_mailer.invitation",
                                        locale: "fr", visit: past, status: "queued", created_at: 3.hours.ago) # en retard
      described_class.perform_now(invitation, "VisitorMailer", "invitation", {})
      expect([ overstay.reload, invitation.reload ].map { |n| [ n.status, n.error ] }).to eq([ %w[failed périmé], %w[failed périmé] ])
      expect(AuditEvent.where(action: "notification.failed").map { |e| e.after_data["reason"] }).to eq(%w[stale stale])
    end
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  # Revue 97066a0 (LOW) : messagerie surchargée par l'entité, pour l'appel comme pour la clé du coupe-circuit.
  it "remet par la messagerie réglée pour l'entité, et nomme son coupe-circuit d'après elle" do
    with_tenant(acme) { acme.update!(settings: acme.settings.to_h.merge("adapters" => { "messaging" => "smtp" })) }
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging_fallback).and_return("fake")
    keys = []
    allow(Seuil::CircuitBreaker).to receive(:call).and_wrap_original { |original, key, **options, &block| keys << key; original.call(key, **options, &block) }
    smtp = Seuil::Adapters::Messaging::Smtp.new(delivery_method: :test)
    allow(Seuil::Adapters::Messaging::Smtp).to receive(:new).and_return(smtp)
    notification = queue
    with_tenant(acme) { described_class.perform_now(notification, "HostMailer", "visitor_arrived", { check_in: check_in }) }
    expect([ notification.reload.status, keys.first ]).to eq([ "sent", "messaging:smtp" ]) # puis le circuit propre au relais (smtp-auth)
    expect(keys).not_to include("messaging:fake") # jamais l'adaptateur global
  end

  # Régression de 2095cd3 (emails_followed_spec, l'après-midi) : une invitation créée à l'instant pour une visite du jour
  # dont le créneau est passé part quand même (le visiteur peut encore venir) ; seule une invitation EN RETARD est périmée.
  it "envoie une invitation créée à l'instant même si le créneau de la visite du jour est passé" do
    with_tenant(acme) do
      earlier = create(:visit, site: site, scheduled_at: 3.hours.ago, duration_min: 60) # finie depuis 2 h
      participation = create(:visit_visitor, visit: earlier, visitor: create(:visitor, email: "lea@ex.example"))
      fresh = Notification.create!(channel: "email", recipient: "lea@ex.example", template: "visitor_mailer.invitation",
                                   locale: "fr", visit: earlier, status: "queued")
      described_class.perform_now(fresh, "VisitorMailer", "invitation", { visit_visitor: participation })
      expect([ fresh.reload.status, fresh.error ]).to eq([ "sent", nil ])
    end
  end
end
