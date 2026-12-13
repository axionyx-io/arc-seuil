# frozen_string_literal: true

require "rails_helper"
require "mail" # Mail.new ci-dessous : chargé ici, pas par une autre spec (échec seule, audit du 17/11)

# Rejets synchrones (INT-03, Q-L2-12) : 5xx → échec définitif sans relance ; 4xx → relance ; tentatives comptées.
RSpec.describe NotificationDeliveryJob, "#perform", :roles do # rejets synchrones
  let(:acme) { create(:tenant, :acme) }
  let(:notification) { with_tenant(acme) { create(:notification, template: "admin_mailer.directory_sync_aborted", recipient: "admin@acme.example") } }

  def deliver_with(error)
    smtp = Seuil::Adapters::Messaging::Smtp.new(delivery_method: :test)
    allow(smtp).to receive(:deliver).and_wrap_original { raise error }
    allow(Seuil::Adapters).to receive(:for).with(:messaging, tenant: anything).and_return(smtp)
    params = { tenant: acme, deactivations: 3, active: 10 }
    with_tenant(acme) { described_class.new(notification, "AdminMailer", "directory_sync_aborted", params).perform_now }
  end

  it "marque un refus 5xx en échec sans relance, avec le code seulement" do
    smtp = Seuil::Adapters::Messaging::Smtp.new(delivery_method: :smtp)
    allow(Mail::Message).to receive(:new).and_call_original
    expect { smtp.deliver(Mail.new(to: "x@y.example").tap { |m| allow(m).to receive(:deliver).and_raise(Net::SMTPFatalError.new("550 5.1.1 user unknown x@y.example")) }) }
      .to raise_error(Seuil::Adapters::Messaging::Base::Rejected, "SMTP 550")
    deliver_with(Seuil::Adapters::Messaging::Base::Rejected.new("SMTP 550"))
    expect(notification.reload).to have_attributes(status: "failed", error: "SMTP 550", attempts: 1)
    expect(SolidQueue::Job.where(class_name: described_class.name, finished_at: nil).count).to eq(0)
  end

  it "remet en file un refus temporaire (4xx) et compte la tentative" do
    smtp = Seuil::Adapters::Messaging::Smtp.new(delivery_method: :smtp)
    expect { smtp.deliver(Mail.new(to: "x@y.example").tap { |m| allow(m).to receive(:deliver).and_raise(Net::SMTPServerBusy.new("451 4.7.1 try later")) }) }
      .to raise_error(Seuil::Adapters::Messaging::Base::Unavailable, "SMTP 451")
    deliver_with(Seuil::Adapters::Messaging::Base::Unavailable.new("SMTP 451"))
    expect(notification.reload).to have_attributes(status: "queued", attempts: 1)
  ensure
    SolidQueue::Job.where(class_name: described_class.name).delete_all
  end
end
