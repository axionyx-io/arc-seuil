# frozen_string_literal: true

require "rails_helper"
require "mail" # Mail::TestMailer doublé avant tout rendu d'e-mail (selon la graine)

# Exigences couvertes : NOT-01, NOT-03, INT-03 (résilience : panne Microsoft 365 du 12-13/11/2026)
# Graph indisponible → l'avis d'arrivée part par le relais SMTP de secours, au lieu d'échouer après cinq tentatives.
RSpec.describe "Messagerie : transport de secours si Graph est en panne", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:notification) { with_tenant(acme) { create(:notification, template: "admin_mailer.directory_sync_aborted", recipient: "admin@acme.example") } }
  let(:graph_down) do
    Class.new(Seuil::Adapters::Messaging::Base) do
      attr_reader :calls

      def initialize = (@calls = 0)
      def status(ref) = ref
      def healthy? = false

      def deliver(_mail)
        @calls += 1
        raise Seuil::Adapters::Messaging::Base::Unavailable, "Graph HTTP 503"
      end
    end.new
  end
  let(:smtp) { Seuil::Adapters::Messaging::Smtp.new(delivery_method: :test) }

  def configure(fallback:, primary: graph_down)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging_fallback).and_return(fallback)
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging).and_return("microsoft365")
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:messaging, tenant: anything).and_return(primary) # messagerie de l'entité
    allow(Seuil::Adapters).to receive(:for).with(:messaging, name: "smtp").and_return(smtp)
  end

  def perform(record = notification)
    params = { tenant: acme, deactivations: 3, active: 10 }
    with_tenant(acme) { NotificationDeliveryJob.new(record, "AdminMailer", "directory_sync_aborted", params).perform_now }
  end

  before { ActionMailer::Base.deliveries.clear }

  it "Graph en panne : le message part par SMTP, la notification est « sent » et le journal nomme le transport" do
    configure(fallback: "smtp")
    perform
    expect(notification.reload).to have_attributes(status: "sent", attempts: 1)
    expect(ActionMailer::Base.deliveries.map(&:to)).to eq([ [ "admin@acme.example" ] ])
    event = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "notification.sent" }
    expect(event.after_data).to include("transport" => "smtp")
    expect(event.after_data.to_s).not_to include("admin@acme.example")
  end

  it "coupe-circuit : après 3 indisponibilités de Graph en 30 s, les envois suivants ne le sollicitent plus" do
    configure(fallback: "smtp")
    records = [ notification ] + Array.new(4) do |i|
      with_tenant(acme) { create(:notification, template: "admin_mailer.directory_sync_aborted", recipient: "r#{i}@acme.example") }
    end
    records.each { |record| perform(record) }
    expect([ graph_down.calls, ActionMailer::Base.deliveries.size, records.map { |r| r.reload.status }.uniq ]).to eq([ 3, 5, [ "sent" ] ])
  end

  it "sans secours configuré : comportement inchangé (remise en file pour relance)" do
    configure(fallback: nil)
    perform
    expect(notification.reload).to have_attributes(status: "queued", attempts: 1)
    expect(ActionMailer::Base.deliveries).to be_empty
  ensure
    SolidQueue::Job.where(class_name: NotificationDeliveryJob.name).delete_all
  end

  it "un refus définitif de Graph (adresse refusée) n'est jamais rejoué par SMTP" do
    rejecting = graph_down
    allow(rejecting).to receive(:deliver).and_raise(Seuil::Adapters::Messaging::Base::Rejected, "Graph HTTP 400")
    configure(fallback: "smtp", primary: rejecting)
    perform
    expect(notification.reload).to have_attributes(status: "failed", error: "Graph HTTP 400")
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "secours lui aussi en panne : remise en file, aucun double envoi" do
    configure(fallback: "smtp")
    allow(smtp).to receive(:deliver).and_raise(Seuil::Adapters::Messaging::Base::Unavailable, "SMTP ECONNREFUSED")
    perform
    expect(notification.reload).to have_attributes(status: "queued", attempts: 1)
    expect(smtp).to have_received(:deliver).once
  ensure
    SolidQueue::Job.where(class_name: NotificationDeliveryJob.name).delete_all
  end

  it "relais SMTP seul (sans Graph) coupé en pleine remise (ECONNRESET) : remis en file pour relance, jamais « failed »" do
    configure(fallback: nil, primary: smtp)
    transport = instance_double(Mail::TestMailer)
    allow(transport).to receive(:deliver!).and_raise(Errno::ECONNRESET)
    allow(Mail::TestMailer).to receive(:new).and_return(transport)
    perform
    expect(notification.reload).to have_attributes(status: "queued", attempts: 1)
    expect(SolidQueue::Job.where(class_name: NotificationDeliveryJob.name).count).to eq(1)
  ensure
    SolidQueue::Job.where(class_name: NotificationDeliveryJob.name).delete_all
  end

  it "Graph en panne et secours SMTP coupé (EHOSTUNREACH) : remis en file, aucun double envoi" do
    configure(fallback: "smtp")
    transport = instance_double(Mail::TestMailer)
    allow(transport).to receive(:deliver!).and_raise(Errno::EHOSTUNREACH)
    allow(Mail::TestMailer).to receive(:new).and_return(transport)
    perform
    expect(notification.reload).to have_attributes(status: "queued", attempts: 1)
    expect(transport).to have_received(:deliver!).once
  ensure
    SolidQueue::Job.where(class_name: NotificationDeliveryJob.name).delete_all
  end

  # P5 : sans secours, une panne de 18 h ne perd plus les invitations ; un avis d'arrivée ne part jamais des heures après.
  it "sans secours : relances étalées sur plus de 18 h (13 essais), au lieu d'≈ 6 min" do
    waits = NotificationDeliveryJob::RETRY_WAITS
    expect([ waits.size + 1, waits.sum > 18.hours, waits.sum < 24.hours ]).to eq([ 13, true, true ])
  end

  it "un avis d'arrivée de plus de 2 h n'est jamais envoyé en retard : « périmé », journalisé, Graph non sollicité" do
    configure(fallback: nil)
    late = with_tenant(acme) do
      create(:notification, template: "host_mailer.visitor_arrived", recipient: "hote@acme.example", created_at: 3.hours.ago)
    end
    with_tenant(acme) { NotificationDeliveryJob.new(late, "HostMailer", "visitor_arrived", {}).perform_now }
    expect(late.reload).to have_attributes(status: "failed", error: "périmé")
    expect(graph_down.calls).to eq(0)
    event = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "notification.failed" }
    expect(event.after_data).to eq("reason" => "stale")
  end

  it "un message sans échéance (alerte de synchronisation de l'annuaire) part même en retard" do
    configure(fallback: "smtp")
    late = with_tenant(acme) do
      create(:notification, template: "admin_mailer.directory_sync_aborted", recipient: "admin@acme.example", created_at: 20.hours.ago)
    end
    perform(late)
    expect(late.reload.status).to eq("sent")
  end
end
