# frozen_string_literal: true

# Fournisseur OIDC simulé (INT-09) : clés RSA, document de découverte, JWKS, et point de jeton servis par WebMock.
# Le point de jeton vérifie le PKCE comme le ferait Entra ID (SHA-256 du vérificateur = défi de la demande) et rend un
# jeton d'identité signé portant le nonce de la demande. Sert les request specs et les specs système (l'autorisation y
# est simulée par FakeOidc::AuthorizeApp, montée devant l'application du serveur Capybara).
module FakeOidc
  class Idp
    attr_reader :issuer, :client_id, :key, :kid, :codes, :token_requests

    def initialize(name: "acme", client_id: "seuil-#{name}", key_bits: 2048)
      @issuer = "https://login.#{name}-idp.example/#{SecureRandom.uuid}/v2.0"
      @client_id = client_id
      @key = OpenSSL::PKey::RSA.generate(key_bits)
      @kid = "kid-#{SecureRandom.hex(4)}"
      @codes = {}
      @token_requests = 0
    end

    def host = URI(issuer).host
    def authorization_endpoint = "https://#{host}/oauth2/v2.0/authorize"
    def token_endpoint = "https://#{host}/oauth2/v2.0/token"
    def jwks_uri = "https://#{host}/discovery/v2.0/keys"

    def discovery
      { "issuer" => issuer, "authorization_endpoint" => authorization_endpoint, "token_endpoint" => token_endpoint,
        "jwks_uri" => jwks_uri, "id_token_signing_alg_values_supported" => [ "RS256" ] }
    end

    def jwk(key = @key, kid: @kid)
      { "kty" => "RSA", "use" => "sig", "kid" => kid, "n" => b64(key.n.to_s(2)), "e" => b64(key.e.to_s(2)) }
    end

    def jwks = { "keys" => [ jwk ] }

    def default_claims(overrides = {})
      now = Time.current.to_i
      { "iss" => issuer, "aud" => client_id, "sub" => "sub-#{SecureRandom.hex(6)}", "iat" => now, "nbf" => now,
        "exp" => now + 3600, "name" => "Bea Keller", "preferred_username" => "bea.keller@acme.example",
        "email" => "bea.keller@acme.example", "groups" => [] }.merge(overrides)
    end

    # Jeton signé (RS256 par défaut) ; header et clé surchargeables pour forger des jetons invalides.
    def id_token(claims, header: {}, key: @key, signature: nil)
      head = { "alg" => "RS256", "typ" => "JWT", "kid" => @kid }.merge(header).compact
      input = "#{b64(head.to_json)}.#{b64(claims.to_json)}"
      sig = signature || key.sign("SHA256", input)
      "#{input}.#{b64(sig)}"
    end

    # Le navigateur arrive à l'autorisation (adresse de redirection d'Arc Seuil) : code émis pour ces revendications.
    def authorize(location, claims = {})
      query = Rack::Utils.parse_query(URI(location).query)
      raise "client inattendu" unless query["client_id"] == client_id && query["code_challenge_method"] == "S256"

      code = "code-#{SecureRandom.hex(8)}"
      @codes[code] = { claims: default_claims(claims).merge("nonce" => query["nonce"]), challenge: query["code_challenge"],
                       redirect_uri: query["redirect_uri"] }
      { code: code, state: query["state"], redirect_uri: query["redirect_uri"] }
    end

    # Stubs WebMock : découverte, JWKS et jeton. `token:` remplace la réponse du point de jeton (panne, réponse forgée).
    def stub!(token: nil)
      WebMock.stub_request(:get, "#{issuer}/.well-known/openid-configuration").to_return(json(discovery))
      WebMock.stub_request(:get, jwks_uri).to_return { json(jwks) }
      WebMock.stub_request(:post, token_endpoint).to_return do |request|
        @token_requests += 1
        token ? token.call(request) : token_response(request)
      end
      self
    end

    def token_response(request)
      form = Rack::Utils.parse_query(request.body)
      grant = @codes.delete(form["code"])
      return json({ "error" => "invalid_grant" }, status: 400) unless grant && form["client_id"] == client_id
      return json({ "error" => "invalid_grant" }, status: 400) unless form["redirect_uri"] == grant[:redirect_uri]

      challenge = b64(Digest::SHA256.digest(form["code_verifier"].to_s))
      return json({ "error" => "invalid_grant", "error_description" => "PKCE" }, status: 400) unless challenge == grant[:challenge]

      json({ "token_type" => "Bearer", "id_token" => id_token(grant[:claims]), "access_token" => "opaque" })
    end

    def json(body, status: 200)
      { status: status, body: body.to_json, headers: { "Content-Type" => "application/json" } }
    end

    def b64(bytes) = Base64.urlsafe_encode64(bytes, padding: false)
  end

  # Départ vers le fournisseur : adresse du lien de la page de départ (jamais une 302, bloquée par form-action 'self').
  def provider_url
    return nil unless response.status == 200

    Nokogiri::HTML(response.body).at_css("a#sso-go")&.[]("href")
  end

  # Fournisseur réglé et activé pour l'entité, domaines prouvés.
  def configure_oidc!(tenant, idp, domains: [ "acme.example" ], groups_claim: "groups", metadata: true)
    ActsAsTenant.with_tenant(tenant) do
      provider = SsoProvider.create!(issuer: idp.issuer, client_id: idp.client_id, client_secret: "secret-#{SecureRandom.hex(4)}",
                                      enabled: true, groups_claim: groups_claim)
      provider.update!(discovery: idp.discovery, jwks: idp.jwks, metadata_fetched_at: Time.current) if metadata
      domains.each { |domain| provider.domains.create!(domain: domain, verified_at: Time.current, verified_by: "operator") }
      provider
    end
  end

  # Les appels sortants du fournisseur passent la garde SSRF : nom résolu vers une adresse publique de documentation.
  def resolve_idp_publicly!
    allow(Resolv).to receive(:getaddresses).and_call_original
    allow(Resolv).to receive(:getaddresses).with(/-idp\.example\z/).and_return([ "203.0.113.10" ])
  end
end

RSpec.configure do |config|
  config.include FakeOidc
end
