# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09 (jeton d'identité OIDC vérifié strictement), SECU-03
RSpec.describe Oidc::IdToken do
  let(:idp) { FakeOidc::Idp.new }
  let(:nonce) { "nonce-#{SecureRandom.hex(4)}" }
  let(:claims) { idp.default_claims("nonce" => nonce) }

  def verify(token, jwks: idp.jwks, issuer: idp.issuer, client_id: idp.client_id, expected_nonce: nonce)
    described_class.verify(token, jwks: jwks, issuer: issuer, client_id: client_id, nonce: expected_nonce)
  end

  def reason_for(token, **)
    verify(token, **)
    nil
  rescue described_class::Invalid => e
    e.reason
  end

  it "accepte un jeton RS256 signé par la clé du JWKS et rend ses revendications" do
    expect(verify(idp.id_token(claims))).to include("sub" => claims["sub"], "preferred_username" => "bea.keller@acme.example")
  end

  it "refuse un jeton forgé : signature d'une autre clé, contenu modifié après signature" do
    other = OpenSSL::PKey::RSA.generate(2048)
    expect(reason_for(idp.id_token(claims, key: other))).to eq(:bad_signature)
    head, _body, sig = idp.id_token(claims).split(".")
    tampered = "#{head}.#{idp.b64(claims.merge("groups" => [ "admins" ]).to_json)}.#{sig}"
    expect(reason_for(tampered)).to eq(:bad_signature)
  end

  it "refuse « none », HS256 signé avec la clé publique comme secret (confusion d'algorithme), ES256 et PS256" do
    expect(reason_for(idp.id_token(claims, header: { "alg" => "none" }, signature: ""))).to eq(:malformed)
    expect(reason_for(idp.id_token(claims, header: { "alg" => "none" }, signature: "x"))).to eq(:algorithm)
    hs_input = "#{idp.b64({ alg: "HS256", kid: idp.kid }.to_json)}.#{idp.b64(claims.to_json)}"
    hs = "#{hs_input}.#{idp.b64(OpenSSL::HMAC.digest("SHA256", idp.key.public_key.to_pem, hs_input))}"
    expect(reason_for(hs)).to eq(:algorithm)
    %w[ES256 PS256 RS512].each { |alg| expect(reason_for(idp.id_token(claims, header: { "alg" => alg }))).to eq(:algorithm) }
  end

  it "ne lit jamais une clé fournie par le jeton lui-même (jwk, jku, x5u, x5c) ni un en-tête « crit »" do
    attacker = OpenSSL::PKey::RSA.generate(2048)
    embedded = idp.id_token(claims, key: attacker, header: { "jwk" => idp.jwk(attacker) })
    expect(reason_for(embedded)).to eq(:embedded_key)
    expect(reason_for(idp.id_token(claims, header: { "jku" => "https://evil.example/keys" }))).to eq(:embedded_key)
    expect(reason_for(idp.id_token(claims, header: { "crit" => [ "exp" ] }))).to eq(:critical_header)
  end

  it "clé inconnue (kid absent du JWKS, ou sans kid quand le JWKS en a plusieurs) : UnknownKey (rotation)" do
    expect { verify(idp.id_token(claims, header: { "kid" => "autre" })) }.to raise_error(described_class::UnknownKey)
    two = { "keys" => [ idp.jwk, idp.jwk(OpenSSL::PKey::RSA.generate(2048), kid: "k2") ] }
    expect { verify(idp.id_token(claims, header: { "kid" => nil }), jwks: two) }.to raise_error(described_class::UnknownKey)
    expect(verify(idp.id_token(claims, header: { "kid" => nil }))).to be_a(Hash) # une seule clé : sans ambiguïté
  end

  it "refuse une clé RSA de moins de 2048 bits et une clé à usage de chiffrement" do
    weak = FakeOidc::Idp.new(key_bits: 1024)
    expect(reason_for(weak.id_token(weak.default_claims("nonce" => nonce)), jwks: weak.jwks, issuer: weak.issuer, client_id: weak.client_id)).to eq(:weak_key)
    enc = { "keys" => [ idp.jwk.merge("use" => "enc") ] }
    expect { verify(idp.id_token(claims), jwks: enc) }.to raise_error(described_class::UnknownKey)
  end

  it "refuse un autre émetteur, une autre audience, et plusieurs audiences sans azp = client" do
    expect(reason_for(idp.id_token(claims.merge("iss" => "https://login.globex-idp.example/x/v2.0")))).to eq(:issuer)
    expect(reason_for(idp.id_token(claims.merge("aud" => "seuil-globex")))).to eq(:audience)
    expect(reason_for(idp.id_token(claims.merge("aud" => [ idp.client_id, "autre" ])))).to eq(:authorized_party)
    expect(verify(idp.id_token(claims.merge("aud" => [ idp.client_id, "autre" ], "azp" => idp.client_id)))).to be_a(Hash)
    expect(reason_for(idp.id_token(claims.merge("azp" => "autre")))).to eq(:authorized_party)
  end

  it "refuse un jeton expiré, pas encore valable, sans iat ou émis il y a plus de 10 minutes (tolérance 60 s)" do
    now = Time.current.to_i
    expect(reason_for(idp.id_token(claims.merge("exp" => now - 61)))).to eq(:expired)
    expect(verify(idp.id_token(claims.merge("exp" => now - 30)))).to be_a(Hash)
    expect(reason_for(idp.id_token(claims.merge("nbf" => now + 120)))).to eq(:not_yet_valid)
    expect(reason_for(idp.id_token(claims.except("iat")))).to eq(:issued_at)
    expect(reason_for(idp.id_token(claims.merge("iat" => now - 700)))).to eq(:issued_at)
    expect(reason_for(idp.id_token(claims.merge("exp" => (now + 3600).to_s)))).to eq(:expired)
  end

  it "refuse un nonce absent, différent ou rejoué d'une autre demande, et un sujet absent" do
    expect(reason_for(idp.id_token(claims.except("nonce")))).to eq(:nonce)
    expect(reason_for(idp.id_token(claims), expected_nonce: "nonce-d-une-autre-demande")).to eq(:nonce)
    expect(reason_for(idp.id_token(claims), expected_nonce: "")).to eq(:nonce)
    expect(reason_for(idp.id_token(claims.except("sub")))).to eq(:subject)
  end

  it "refuse un jeton mal formé ou démesuré sans lever autre chose que Invalid" do
    [ "", "a.b", "a.b.c.d", "!!.@@.##", "#{"a" * 20_000}.b.c", "e30.e30.", "W10.e30.e30" ].each do |token|
      expect { verify(token) }.to raise_error(described_class::Invalid)
    end
  end
end
