# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes (tableau de recette du lot 2) : INT-05.

RSpec.describe Seuil::Adapters::Intranet do
  describe Seuil::Adapters::Intranet::Fake do
    let(:adapter) { described_class.new }

    it_behaves_like "un adaptateur intranet"
  end

  describe Seuil::Adapters::Intranet::Webhook do
    let(:adapter) { described_class.new(url: "https://intranet.acme.example/seuil/visits", secret: "secret-de-test") }
    let(:announcement) do
      Seuil::Adapters::Intranet::Announcement.new(id: "A-9", title: "Visite", starts_at: Time.utc(2026, 10, 22, 9), site: "Hall",
                                                  company: "Radium SA", tenant: "acme")
    end

    before do
      stub_request(:post, "https://intranet.acme.example/seuil/visits").to_return(status: 202)
      stub_request(:delete, %r{https://intranet\.acme\.example/seuil/visits/A-\d+}).to_return(status: 204)
    end

    it_behaves_like "un adaptateur intranet"

    it "signe « horodatage.méthode.chemin.corps » en HMAC-SHA256, et signale un intranet en erreur", :frozen_clock do
      adapter.publish(announcement)
      body = JSON.generate(announcement.to_h)
      timestamp = Time.current.to_i.to_s
      signed = "#{timestamp}.POST./seuil/visits.#{body}"
      expect(WebMock).to have_requested(:post, "https://intranet.acme.example/seuil/visits")
        .with(body: body, headers: { "X-Seuil-Timestamp" => timestamp,
                                     "X-Seuil-Signature" => "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', 'secret-de-test', signed)}" })
      expect(JSON.parse(body)).to include("visitors" => []) # aucun nom sans l'option de l'entité (VIS-12, Q-L3-7)

      stub_request(:post, "https://intranet.acme.example/seuil/visits").to_return(status: 500)
      expect { adapter.publish(announcement) }.to raise_error(Seuil::Adapters::Intranet::Base::Unavailable)
      expect { described_class.new(url: nil, secret: nil) }.to raise_error(ArgumentError)
    end

    it "signe le chemin d'un retrait (pas de rejeu contre un autre identifiant) et garde la query de l'URL", :frozen_clock do
      with_query = described_class.new(url: "https://intranet.acme.example/seuil/visits?site=hall", secret: "secret-de-test")
      stub_request(:delete, "https://intranet.acme.example/seuil/visits/A-9?site=hall").to_return(status: 204)
      with_query.unpublish(Seuil::Adapters::Intranet::PublicationRef.new(id: "A-9", status: "published"))
      expected = described_class.signature("secret-de-test", Time.current.to_i.to_s, "DELETE", "/seuil/visits/A-9?site=hall", "")
      expect(WebMock).to have_requested(:delete, "https://intranet.acme.example/seuil/visits/A-9?site=hall")
        .with(headers: { "X-Seuil-Signature" => expected })
      other = described_class.signature("secret-de-test", Time.current.to_i.to_s, "DELETE", "/seuil/visits/A-10?site=hall", "")
      expect(other).not_to eq(expected)
    end

    it "traite une coupure réseau comme passagère (reprise), pas comme un abandon" do
      [ Errno::ECONNRESET, EOFError, Errno::EHOSTUNREACH ].each do |error|
        stub_request(:post, "https://intranet.acme.example/seuil/visits").to_raise(error)
        expect { adapter.publish(announcement) }.to raise_error(Seuil::Adapters::Intranet::Base::Unavailable)
      end
    end

    it "exige HTTPS, respecte la liste d'hôtes autorisés et ne suit aucune redirection (§4.5)" do
      expect { described_class.new(url: "http://intranet.acme.example/x", secret: "s") }.to raise_error(ArgumentError, /HTTPS/)
      expect { described_class.new(url: "https://autre.example/x", secret: "s", allowed_hosts: "intranet.acme.example") }
        .to raise_error(ArgumentError, /hôte/)
      expect(described_class.new(url: "https://intranet.acme.example/x", secret: "s", allowed_hosts: "intranet.acme.example")).to be_a(described_class)
      stub_request(:post, "https://intranet.acme.example/seuil/visits").to_return(status: 302, headers: { "Location" => "https://evil.example/" })
      expect { adapter.publish(announcement) }.to raise_error(Seuil::Adapters::Intranet::Base::Error, /redirection/)
      expect(WebMock).not_to have_requested(:any, "https://evil.example/")
    end
  end
end
