# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09 (adaptateur OIDC par entité), SECU-03, DISP-02 (résilience R1)
RSpec.describe Seuil::Adapters::Directory::Oidc, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:idp) { FakeOidc::Idp.new(name: "acme") }

  before { resolve_idp_publicly! }

  def adapter_for(provider) = described_class.new(provider)

  describe "clé du coupe-circuit (revue sécurité 2a6bf76, LOW-2)" do
    it "deux entités = deux clés, même avec le même fournisseur ; la panne de l'une n'ouvre pas le circuit de l'autre" do
      shared = FakeOidc::Idp.new(name: "groupe")
      a = adapter_for(configure_oidc!(acme, shared, domains: [ "acme.example" ]))
      g = adapter_for(configure_oidc!(globex, shared, domains: [ "globex.example" ]))
      expect(a.circuit_key).not_to eq(g.circuit_key)
      expect(a.circuit_key).to start_with("directory:oidc:#{acme.public_id}:")
      expect(Seuil::Adapters::Directory::Base.new.circuit_key).to eq("directory:base")

      WebMock.stub_request(:post, shared.token_endpoint).to_timeout
      3.times { expect { a.exchange_code(code: "c", verifier: "v", redirect_uri: "https://seuil.example/app/sso/callback") }.to raise_error(described_class::Unreachable) }
      expect([ a.circuit_open?, g.circuit_open? ]).to eq([ true, false ])
      expect(Seuil::CircuitBreaker.open_counts).to eq("directory" => 1)
    end

    it "la clé change avec l'émetteur ou le client, et ne porte aucune donnée personnelle" do
      provider = configure_oidc!(acme, idp)
      before = adapter_for(provider).circuit_key
      with_tenant(acme) { provider.update!(client_id: "autre-client") }
      expect(adapter_for(provider).circuit_key).not_to eq(before)
      expect(before).not_to include(idp.issuer)
    end
  end

  describe "métadonnées en cache (R1)" do
    it "lit découverte et JWKS, puis garde la dernière version valable pendant une panne" do
      idp.stub!
      provider = configure_oidc!(acme, idp, metadata: false)
      with_tenant(acme) { adapter_for(provider).refresh_metadata! }
      expect(provider.reload.jwks).to eq(idp.jwks)
      fetched = provider.metadata_fetched_at

      WebMock.reset!
      WebMock.stub_request(:get, "#{idp.issuer}/.well-known/openid-configuration").to_timeout
      with_tenant(acme) { expect { adapter_for(provider).refresh_metadata! }.to raise_error(described_class::Unavailable) }
      provider.reload
      expect([ provider.jwks, provider.metadata_fetched_at, provider.metadata_failed_at.present? ]).to eq([ idp.jwks, fetched, true ])
    end

    it "refuse un document de découverte qui annonce un autre émetteur ou un point non HTTPS, sans rien remplacer" do
      provider = configure_oidc!(acme, idp)
      WebMock.stub_request(:get, "#{idp.issuer}/.well-known/openid-configuration")
             .to_return(idp.json(idp.discovery.merge("issuer" => "https://login.evil-idp.example/v2.0")))
      with_tenant(acme) { expect { adapter_for(provider).refresh_metadata! }.to raise_error(described_class::Unavailable, /émetteur/) }
      WebMock.stub_request(:get, "#{idp.issuer}/.well-known/openid-configuration")
             .to_return(idp.json(idp.discovery.merge("token_endpoint" => "http://login.acme-idp.example/token")))
      with_tenant(acme) { expect { adapter_for(provider).refresh_metadata! }.to raise_error(described_class::Unavailable, /HTTPS/) }
      expect(provider.reload.discovery).to eq(idp.discovery)
    end

    it "clé du jeton inconnue (rotation) : JWKS relu une fois, au plus toutes les 5 minutes" do
      provider = configure_oidc!(acme, idp)
      with_tenant(acme) { provider.update!(metadata_fetched_at: 10.minutes.ago) }
      rotated = OpenSSL::PKey::RSA.generate(2048)
      new_jwks = { "keys" => [ idp.jwk(rotated, kid: "nouvelle") ] }
      WebMock.stub_request(:get, "#{idp.issuer}/.well-known/openid-configuration").to_return(idp.json(idp.discovery))
      jwks_stub = WebMock.stub_request(:get, idp.jwks_uri).to_return(idp.json(new_jwks))
      token = idp.id_token(idp.default_claims("nonce" => "n"), key: rotated, header: { "kid" => "nouvelle" })
      with_tenant(acme) { expect(adapter_for(provider).verify_id_token(token, nonce: "n")["sub"]).to be_present }
      forged = idp.id_token(idp.default_claims("nonce" => "n"), header: { "kid" => "inconnue" })
      with_tenant(acme) { expect { adapter_for(provider.reload).verify_id_token(forged, nonce: "n") }.to raise_error(Oidc::IdToken::UnknownKey) }
      expect(jwks_stub).to have_been_requested.once
    end
  end

  describe "appels au fournisseur" do
    it "garde SSRF : un émetteur qui se résout vers une adresse interne n'est jamais appelé" do
      provider = configure_oidc!(acme, idp, metadata: false)
      allow(Resolv).to receive(:getaddresses).with(idp.host).and_return([ "169.254.169.254" ])
      with_tenant(acme) { expect { adapter_for(provider).refresh_metadata! }.to raise_error(described_class::Unavailable, /adresse refusée/) }
      allow(Resolv).to receive(:getaddresses).with(idp.host).and_return([ "10.0.0.5" ])
      with_tenant(acme) { expect { adapter_for(provider).refresh_metadata! }.to raise_error(described_class::Unavailable, /adresse refusée/) }
      expect(WebMock).not_to have_requested(:get, /#{Regexp.escape(idp.host)}/)
    end

    it "code refusé par le fournisseur (400) : Rejected, sans ouvrir le circuit ; 5xx : Unavailable" do
      provider = configure_oidc!(acme, idp)
      WebMock.stub_request(:post, idp.token_endpoint).to_return(idp.json({ "error" => "invalid_grant" }, status: 400))
      adapter = adapter_for(provider)
      5.times { expect { adapter.exchange_code(code: "x", verifier: "v", redirect_uri: "https://s.example/cb") }.to raise_error(described_class::Rejected) }
      expect(adapter.circuit_open?).to be(false)
      WebMock.stub_request(:post, idp.token_endpoint).to_return(status: 503, body: "")
      expect { adapter.exchange_code(code: "x", verifier: "v", redirect_uri: "https://s.example/cb") }.to raise_error(described_class::Unavailable)
    end

    it "n'accepte aucun mot de passe et ne cherche personne (pas de flux ROPC, pas de recherche d'annuaire)" do
      adapter = adapter_for(configure_oidc!(acme, idp))
      expect([ adapter.authenticate("bea.keller@acme.example", "x"), adapter.find_user("x"), adapter.search_users("bea") ]).to eq([ nil, nil, [] ])
      expect(adapter.mode).to eq("real")
    end
  end
end
