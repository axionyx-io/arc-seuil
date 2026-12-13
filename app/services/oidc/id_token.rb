# frozen_string_literal: true

module Oidc
  # Vérification stricte d'un jeton d'identité OIDC (INT-09 ; OpenID Connect Core §3.1.3.7, RFC 7515/7517/7519).
  # Écrite sur OpenSSL de la bibliothèque standard, sans dépendance : la surface est petite et chaque règle est testée
  # (spec/services/oidc/id_token_spec.rb) avec des jetons forgés.
  # - Algorithme : RS256 SEULEMENT (Entra ID et la plupart des fournisseurs) ; « none », HS* (confusion de clé publique
  #   utilisée comme secret), ES*, PS* et tout en-tête « crit » sont refusés ;
  # - clé : RSA ≥ 2048 bits du JWKS du fournisseur, choisie par `kid` (obligatoire si le JWKS en compte plusieurs),
  #   `use` = sig et `alg` = RS256 quand ils sont donnés ;
  # - revendications : `iss` identique à l'émetteur réglé ; `aud` contient le client, et `azp` = client si plusieurs
  #   audiences ; `exp` futur, `nbf` passé, `iat` présent et récent (≤ 10 min), tolérance d'horloge 60 s ; `nonce`
  #   identique à celui de la demande (comparaison à temps constant) ; `sub` présent.
  class IdToken
    class Invalid < StandardError
      attr_reader :reason

      def initialize(reason)
        @reason = reason
        super("jeton d'identité refusé : #{reason}")
      end
    end

    # Clé inconnue du JWKS : le fournisseur a peut-être fait tourner ses clés (rafraîchir le JWKS, une fois).
    class UnknownKey < Invalid
      def initialize = super(:unknown_key)
    end

    ALGORITHM = "RS256"
    MAX_BYTES = 16 * 1024
    LEEWAY = 60
    MAX_AGE = 600
    MIN_RSA_BITS = 2048

    def self.verify(token, jwks:, issuer:, client_id:, nonce:, now: Time.current)
      new(token).verify(jwks: jwks, issuer: issuer, client_id: client_id, nonce: nonce, now: now)
    end

    def initialize(token)
      @token = token.to_s
    end

    def verify(jwks:, issuer:, client_id:, nonce:, now:)
      header, claims, signing_input, signature = parse
      check_header!(header)
      key = key_for(header, jwks)
      raise Invalid, :bad_signature unless key.verify("SHA256", signature, signing_input)

      check_claims!(claims, issuer: issuer, client_id: client_id, nonce: nonce, now: now.to_i)
      claims
    end

    private

    def parse
      raise Invalid, :malformed if @token.bytesize > MAX_BYTES

      parts = @token.split(".", -1)
      raise Invalid, :malformed unless parts.size == 3 && parts.all? { |part| part.match?(/\A[A-Za-z0-9_-]+\z/) }

      header = json(parts[0])
      claims = json(parts[1])
      [ header, claims, "#{parts[0]}.#{parts[1]}", decode(parts[2]) ]
    end

    def json(segment)
      value = JSON.parse(decode(segment))
      raise Invalid, :malformed unless value.is_a?(Hash)

      value
    rescue JSON::ParserError
      raise Invalid, :malformed
    end

    def decode(segment)
      Base64.urlsafe_decode64(segment)
    rescue ArgumentError
      raise Invalid, :malformed
    end

    def check_header!(header)
      raise Invalid, :algorithm unless header["alg"] == ALGORITHM
      raise Invalid, :critical_header if header.key?("crit")
      # Clés embarquées dans l'en-tête : jamais lues (seul le JWKS du fournisseur fait foi).
      raise Invalid, :embedded_key if (header.keys & %w[jwk jku x5u x5c]).any?
    end

    def key_for(header, jwks)
      keys = Array(jwks.is_a?(Hash) ? jwks["keys"] : nil).select { |jwk| usable?(jwk) }
      kid = header["kid"]
      candidates = kid ? keys.select { |jwk| jwk["kid"] == kid } : keys
      raise UnknownKey if candidates.empty? || (kid.nil? && keys.size > 1)

      rsa(candidates.first)
    end

    def usable?(jwk)
      jwk.is_a?(Hash) && jwk["kty"] == "RSA" && jwk["n"].is_a?(String) && jwk["e"].is_a?(String) &&
        [ nil, "sig" ].include?(jwk["use"]) && [ nil, ALGORITHM ].include?(jwk["alg"])
    end

    # Clé publique RSA (RFC 7518 §6.3.1) : RSAPublicKey PKCS#1 construit depuis n et e.
    def rsa(jwk)
      n = OpenSSL::BN.new(decode(jwk["n"].delete("=")), 2)
      e = OpenSSL::BN.new(decode(jwk["e"].delete("=")), 2)
      raise Invalid, :weak_key if n.num_bits < MIN_RSA_BITS

      OpenSSL::PKey::RSA.new(OpenSSL::ASN1::Sequence.new([ OpenSSL::ASN1::Integer.new(n), OpenSSL::ASN1::Integer.new(e) ]).to_der)
    rescue OpenSSL::PKey::PKeyError, OpenSSL::ASN1::ASN1Error, OpenSSL::BNError
      raise Invalid, :bad_key
    end

    def check_claims!(claims, issuer:, client_id:, nonce:, now:)
      raise Invalid, :issuer unless claims["iss"].is_a?(String) && claims["iss"] == issuer

      audiences = Array(claims["aud"])
      raise Invalid, :audience unless audiences.all?(String) && audiences.include?(client_id)
      raise Invalid, :authorized_party if (audiences.size > 1 || claims.key?("azp")) && claims["azp"] != client_id

      raise Invalid, :expired unless integer?(claims["exp"]) && claims["exp"] > now - LEEWAY
      raise Invalid, :not_yet_valid if claims.key?("nbf") && !(integer?(claims["nbf"]) && claims["nbf"] <= now + LEEWAY)
      raise Invalid, :issued_at unless integer?(claims["iat"]) && claims["iat"] <= now + LEEWAY && claims["iat"] >= now - MAX_AGE - LEEWAY

      expected = nonce.to_s
      raise Invalid, :nonce unless expected.present? && claims["nonce"].is_a?(String) &&
                                   ActiveSupport::SecurityUtils.secure_compare(claims["nonce"], expected)
      raise Invalid, :subject unless claims["sub"].is_a?(String) && claims["sub"].present? && claims["sub"].length <= 255
    end

    def integer?(value) = value.is_a?(Integer)
  end
end
