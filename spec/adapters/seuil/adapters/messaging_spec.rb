# frozen_string_literal: true

require "rails_helper"
require "mail" # chargé à la demande par Action Mailer : sans lui, le 1er exemple (selon la graine) ne connaît pas Mail

# Exigences couvertes (tableau de recette du lot 2) : INT-03, NOT-03 (résilience : coupures réseau du relais SMTP).

RSpec.describe Seuil::Adapters::Messaging do
  describe Seuil::Adapters::Messaging::Fake do
    let(:adapter) { described_class.new }

    it_behaves_like "un adaptateur de messagerie"

    it "peut marquer un rejet" do
      ref = adapter.deliver(Mail.new(to: "x@exemple.example", subject: "s", body: "b"))
      adapter.bounce!(ref)
      expect(adapter.status(ref).status).to eq("bounced")
    end
  end

  describe Seuil::Adapters::Messaging::Smtp do
    let(:adapter) { described_class.new(delivery_method: :test) }

    it_behaves_like "un adaptateur de messagerie"

    it "remet par Action Mailer (méthode de livraison de test ici) et est l'adaptateur par défaut" do
      ActionMailer::Base.deliveries.clear
      adapter.deliver(Mail.new(from: "seuil@acme.example", to: "x@exemple.example", subject: "Test", body: "b"))
      expect(ActionMailer::Base.deliveries.map(&:subject)).to eq([ "Test" ])
      expect(Seuil::Adapters.for(:messaging)).to be_a(described_class)
      expect(adapter).to be_healthy
    end

    def failing_with(error)
      transport = instance_double(Mail::TestMailer)
      allow(transport).to receive(:deliver!).and_raise(error)
      allow(Mail::TestMailer).to receive(:new).and_return(transport)
      Mail.new(from: "seuil@acme.example", to: "d.favre@acme.example", subject: "Test", body: "b")
    end

    # Résilience (14/11/2026) : une coupure réseau était une erreur inconnue, donc un échec définitif de l'e-mail sans
    # relance ni transport de secours. Elle est désormais « indisponible » (relance), sans jamais l'adresse dans le message.
    [ Errno::ECONNRESET, Errno::ECONNABORTED, Errno::EHOSTUNREACH, Errno::ENETUNREACH, Errno::ETIMEDOUT, Errno::EPIPE,
      Errno::ECONNREFUSED, OpenSSL::SSL::SSLError, EOFError, IOError, Net::OpenTimeout, Net::ReadTimeout, SocketError ].each do |error|
      it "#{error.name} (coupure réseau) → indisponible, relancé" do
        mail = failing_with(error.new("d.favre@acme.example"))
        expect { adapter.deliver(mail) }.to raise_error(Seuil::Adapters::Messaging::Base::Unavailable) { |e|
          expect(e.message).to eq("SMTP #{error.name.demodulize}")
        }
      end
    end

    # G5 c6c432a, LOW : un mot de passe faux n'est pas une panne ; relancé au rythme d'une panne, il verrouillerait le
    # compte du relais. Alerte au premier refus, puis plus aucun contact avec le relais pendant 15 min.
    it "535 (identifiants refusés) → mal configuré : alerte au 1er refus (journal + audit, code seul), relais épargné 15 min" do
      acme = create(:tenant, :acme)
      now = [ 1000.0 ]
      allow(Seuil::CircuitBreaker).to receive(:monotonic) { now.first }
      auth = Net::SMTPAuthenticationError.new(Net::SMTP::Response.parse("535 5.7.8 seuil@acme.example: Authentication failed"))
      mail = failing_with(auth)
      logs = []
      allow(Rails.logger).to receive(:error).and_wrap_original { |original, message| logs << message.to_s; original.call(message) }
      misconfigured = Seuil::Adapters::Messaging::Base::Misconfigured
      with_tenant(acme) do
        3.times { expect { adapter.deliver(mail) }.to raise_error(misconfigured) }
        expect(Mail::TestMailer).to have_received(:new).once
        expect(AuditEvent.where(action: "messaging.misconfigured").count).to eq(1)
        now[0] += (15 * 60) + 1
        expect { adapter.deliver(mail) }.to raise_error(misconfigured, "SMTP 535")
        expect(Mail::TestMailer).to have_received(:new).twice
      end
      expect(logs.grep(/messaging\.misconfigured/).size).to eq(2)
      expect(logs.join).not_to include("seuil@acme.example")
      expect(misconfigured.ancestors).to include(Seuil::Adapters::Messaging::Base::Unavailable) # relancé, jamais perdu
    end

    it "4xx (serveur occupé) → indisponible ; 5xx (adresse refusée) → refus définitif, code seul" do
      busy = Net::SMTPServerBusy.new(Net::SMTP::Response.parse("421 4.7.0 d.favre@acme.example essayez plus tard"))
      expect { adapter.deliver(failing_with(busy)) }.to raise_error(Seuil::Adapters::Messaging::Base::Unavailable, "SMTP 421")
      fatal = Net::SMTPFatalError.new(Net::SMTP::Response.parse("550 5.1.1 d.favre@acme.example inconnu"))
      expect { adapter.deliver(failing_with(fatal)) }.to raise_error(Seuil::Adapters::Messaging::Base::Rejected, "SMTP 550")
    end
  end
end
