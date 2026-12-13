# frozen_string_literal: true

require "rails_helper"

# Microsoft 365 par Graph sendMail (INT-03, Q-L2-11), contre des réponses Graph et Entra simulées (WebMock) : MIME en
# base64, jeton client credentials, reprise sur 429/5xx, refus sur 4xx, nouveau jeton sur 401.
RSpec.describe Seuil::Adapters::Messaging::Microsoft365 do
  let(:config) { { tenant_id: "contoso-tenant", client_id: "app-id", client_secret: "secret", mailbox: "accueil@acme.example", timeout: 2 } }
  let(:adapter) { described_class.new(config: config) }
  let(:token_url) { "https://login.microsoftonline.com/contoso-tenant/oauth2/v2.0/token" }
  let(:send_url) { "https://graph.microsoft.com/v1.0/users/accueil%40acme.example/sendMail" }
  let(:mail) { Mail.new(from: "accueil@acme.example", to: "marie@radium.example", subject: "Invitation", body: "Bonjour") }

  before { stub_request(:post, token_url).to_return(status: 200, body: { access_token: "jeton-1", expires_in: 3599 }.to_json) }

  it_behaves_like "un adaptateur de messagerie" do
    before { stub_request(:post, send_url).to_return(status: 202) }
  end

  it "envoie le message MIME complet en base64 avec le jeton de l'application" do
    stub_request(:post, send_url).to_return(status: 202)
    ref = adapter.deliver(mail)
    expect(ref.status).to eq("sent")
    expect(a_request(:post, token_url).with(body: hash_including("grant_type" => "client_credentials",
                                                                  "scope" => "https://graph.microsoft.com/.default"))).to have_been_made.once
    expect(a_request(:post, send_url).with(headers: { "Authorization" => "Bearer jeton-1", "Content-Type" => "text/plain" }) { |req|
      Base64.strict_decode64(req.body).include?("Subject: Invitation")
    }).to have_been_made
  end

  it "reprend sur 429 et 5xx, refuse définitivement sur un autre 4xx, renouvelle le jeton sur 401" do
    stub_request(:post, send_url).to_return({ status: 429 }, { status: 503 }, { status: 400 }, { status: 401 }, { status: 202 })
    expect { adapter.deliver(mail) }.to raise_error(Seuil::Adapters::Messaging::Base::Unavailable)
    expect { adapter.deliver(mail) }.to raise_error(Seuil::Adapters::Messaging::Base::Unavailable)
    expect { adapter.deliver(mail) }.to raise_error(Seuil::Adapters::Messaging::Base::Rejected, "Graph HTTP 400")
    expect(adapter.deliver(mail).status).to eq("sent") # 401 puis 202 avec un nouveau jeton
    expect(a_request(:post, token_url)).to have_been_made.twice
  end

  it "traite une coupure réseau comme passagère (relance), pas comme un échec définitif" do
    [ Errno::EHOSTUNREACH, Errno::ETIMEDOUT, Net::WriteTimeout ].each do |error|
      stub_request(:post, send_url).to_raise(error)
      expect { adapter.deliver(mail) }.to raise_error(Seuil::Adapters::Messaging::Base::Unavailable)
    end
  end

  it "envoie un message trop lourd sans ses pièces jointes facultatives, QR en ligne et .ics conservés" do
    stub_request(:post, send_url).to_return(status: 202)
    heavy = Mail.new(from: "accueil@acme.example", to: "marie@radium.example", subject: "Invitation")
    heavy.html_part = Mail::Part.new { content_type "text/html; charset=UTF-8"; body "<p>Bienvenue</p>" }
    heavy.attachments.inline["qr.png"] = { mime_type: "image/png", content: "PNG" }
    heavy.attachments["invitation.ics"] = { mime_type: "text/calendar", content: "BEGIN:VCALENDAR" }
    heavy.attachments["plan-acces.pdf"] = { mime_type: "application/pdf", content: Random.bytes(3_500_000) }
    adapter.deliver(heavy)
    expect(a_request(:post, send_url).with { |req|
      sent = Mail.new(Base64.strict_decode64(req.body))
      sent.attachments.map(&:filename).sort == %w[invitation.ics qr.png]
    }).to have_been_made
    heavy.attachments["plan-parking.pdf"] = { mime_type: "application/pdf", content: Random.bytes(100) }
    heavy.html_part.body = "x" * 5_000_000
    expect { adapter.deliver(heavy) }.to raise_error(Seuil::Adapters::Messaging::Base::Rejected, /trop lourd/)
  end

  it "refuse de démarrer sans configuration complète" do
    expect { described_class.new(config: config.merge(mailbox: "")) }.to raise_error(ArgumentError, /mailbox/)
  end
end
