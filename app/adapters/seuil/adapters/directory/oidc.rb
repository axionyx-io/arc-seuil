# frozen_string_literal: true

require "net/http"
require "resolv"

module Seuil
  module Adapters
    module Directory
      # Connexion unique OIDC d'UNE entité (INT-09) : Microsoft Entra ID ou tout fournisseur OIDC conforme, flux du code
      # d'autorisation avec PKCE (S256), `state` et `nonce`. Adaptateur de connexion seulement : pas de mot de passe
      # (le flux « ROPC » est refusé par conception), pas de recherche d'annuaire (les hôtes restent ceux du LDAP/AD ou de
      # la copie locale ; Microsoft Graph n'est pas lu ici).
      #
      # Résilience (R1, leçon de la panne Microsoft 365 des 12-13/11/2026) :
      # - découverte et JWKS lus en base (SsoProvider), la dernière version valable sert pendant une panne ; rafraîchis
      #   par OidcMetadataRefreshJob ; lecture en ligne seulement s'ils manquent, ou une fois si la clé du jeton est
      #   inconnue (rotation des clés), au plus toutes les 5 minutes ;
      # - chaque appel au fournisseur est borné à 5 s et passe par Seuil::CircuitBreaker ; seules les pannes
      #   d'infrastructure ouvrent le circuit (un code refusé ou un jeton faux ne le peuvent pas) ;
      # - la clé du circuit porte l'entité ET l'identité de la configuration (émetteur + client) : le fournisseur en
      #   panne d'une entité n'ouvre jamais le circuit d'une autre (revue sécurité 2a6bf76, LOW-2).
      class Oidc < Base
        TIMEOUT = 5
        JWKS_REFRESH_MIN = 5.minutes
        MAX_RESPONSE_BYTES = 512 * 1024
        UNREACHABLE = [ Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET,
                        Errno::EHOSTUNREACH, Errno::ENETUNREACH, Errno::ETIMEDOUT, Errno::EPIPE, SocketError,
                        OpenSSL::SSL::SSLError, EOFError, Timeout::Error ].freeze

        # Réponse refusée du fournisseur (code invalide, client refusé) : ni panne, ni ouverture du circuit.
        class Rejected < Error; end

        attr_reader :provider

        def initialize(provider)
          super()
          @provider = provider
        end

        def circuit_key
          config = Digest::SHA256.hexdigest("#{provider.issuer}\n#{provider.client_id}").first(16)
          "directory:oidc:#{provider.tenant.public_id}:#{config}"
        end

        # Aucun mot de passe ne transite par Arc Seuil pour un compte OIDC.
        def authenticate(_login, _password) = nil
        def find_user(_login) = nil
        def search_users(_query, limit: 10) = []
        def each_user = nil

        def healthy?
          provider.metadata? && !Seuil::CircuitBreaker.open?(circuit_key)
        end

        def circuit_open? = Seuil::CircuitBreaker.open?(circuit_key)

        # Métadonnées présentes, sinon lues en ligne (première connexion après le réglage). Lève Unavailable.
        def ensure_metadata!
          refresh_metadata! unless provider.metadata?
          raise Unavailable, "métadonnées absentes" unless provider.metadata?
        end

        # Relit le document de découverte puis le JWKS ; ne remplace les métadonnées que par une version VALABLE, garde
        # l'ancienne sinon (R1). Retourne vrai si rafraîchies. Lève Unavailable (dont Unreachable) en cas d'échec.
        def refresh_metadata!
          discovery = fetch_json("#{provider.issuer}/.well-known/openid-configuration")
          check_discovery!(discovery)
          jwks = fetch_json(discovery["jwks_uri"])
          raise Unavailable, "JWKS sans clé" unless jwks.is_a?(Hash) && jwks["keys"].is_a?(Array) && jwks["keys"].any?

          provider.update!(discovery: discovery.slice(*DISCOVERY_FIELDS), jwks: { "keys" => jwks["keys"].first(20) },
                           metadata_fetched_at: Time.current, metadata_failed_at: nil, metadata_error: nil)
          true
        rescue Unavailable => e
          provider.update_columns(metadata_failed_at: Time.current, metadata_error: e.message.first(80)) if provider.persisted? # rubocop:disable Rails/SkipsModelValidations
          raise
        end

        def refresh_jwks!
          return false if provider.metadata_fetched_at && provider.metadata_fetched_at > JWKS_REFRESH_MIN.ago

          refresh_metadata!
        end

        def authorization_url(state:, nonce:, code_challenge:, redirect_uri:, login_hint: nil)
          uri = URI(provider.authorization_endpoint)
          query = URI.decode_www_form(uri.query.to_s) + {
            "response_type" => "code", "client_id" => provider.client_id, "redirect_uri" => redirect_uri,
            "scope" => "openid profile email", "state" => state, "nonce" => nonce,
            "code_challenge" => code_challenge, "code_challenge_method" => "S256", "response_mode" => "query"
          }.to_a
          query << [ "login_hint", login_hint ] if login_hint.present?
          uri.query = URI.encode_www_form(query)
          uri.to_s
        end

        # Échange le code contre le jeton d'identité (RFC 6749 §4.1.3, RFC 7636 §4.5) ; retourne le jeton brut.
        def exchange_code(code:, verifier:, redirect_uri:)
          form = { "grant_type" => "authorization_code", "code" => code.to_s, "redirect_uri" => redirect_uri,
                   "client_id" => provider.client_id, "client_secret" => provider.client_secret, "code_verifier" => verifier }
          response = guarded { post_form(provider.token_endpoint, form) }
          code_number = response.code.to_i
          raise Unavailable, "jeton HTTP #{code_number}" if code_number >= 500 || code_number == 429
          raise Rejected, "jeton HTTP #{code_number}" unless code_number.between?(200, 299)

          body = parse_json(response.body)
          raise Rejected, "réponse sans id_token" unless body.is_a?(Hash) && body["id_token"].is_a?(String)

          body["id_token"]
        end

        # Vérifie le jeton (Oidc::IdToken) ; clé inconnue → JWKS relu une fois (rotation), puis nouvel essai.
        def verify_id_token(id_token, nonce:)
          ::Oidc::IdToken.verify(id_token, jwks: provider.jwks, issuer: provider.issuer, client_id: provider.client_id, nonce: nonce)
        rescue ::Oidc::IdToken::UnknownKey => e
          refreshed = begin
            refresh_jwks!
          rescue Unavailable
            false
          end
          raise e unless refreshed

          ::Oidc::IdToken.verify(id_token, jwks: provider.reload.jwks, issuer: provider.issuer, client_id: provider.client_id, nonce: nonce)
        end

        private

        DISCOVERY_FIELDS = %w[issuer authorization_endpoint token_endpoint jwks_uri end_session_endpoint].freeze

        def check_discovery!(discovery)
          raise Unavailable, "découverte illisible" unless discovery.is_a?(Hash)
          raise Unavailable, "émetteur annoncé différent" unless discovery["issuer"].to_s.delete_suffix("/") == provider.issuer
          return if %w[authorization_endpoint token_endpoint jwks_uri].all? { |field| SsoProvider.https_url?(discovery[field]) }

          raise Unavailable, "point non HTTPS"
        end

        # Appel borné derrière le coupe-circuit ; circuit ouvert ou panne → Unreachable.
        def guarded(&)
          Seuil::CircuitBreaker.call(circuit_key, errors: [ Unreachable ], trip_on: [ Unreachable ], &)
        end

        def fetch_json(url)
          response = guarded { request(Net::HTTP::Get.new(checked_uri(url)), url) }
          raise Unavailable, "HTTP #{response.code}" unless response.code.to_i.between?(200, 299)

          parse_json(response.body)
        end

        def parse_json(body)
          raise Unavailable, "réponse trop longue" if body.to_s.bytesize > MAX_RESPONSE_BYTES

          JSON.parse(body.to_s)
        rescue JSON::ParserError
          raise Unavailable, "réponse illisible"
        end

        def post_form(url, form)
          request = Net::HTTP::Post.new(checked_uri(url))
          request["Content-Type"] = "application/x-www-form-urlencoded"
          request.body = URI.encode_www_form(form)
          request(request, url)
        end

        def checked_uri(url)
          raise Unavailable, "URL refusée" unless SsoProvider.https_url?(url)

          URI(url)
        end

        # Connexion sur une adresse vérifiée (garde SSRF des webhooks : jamais une adresse interne) ; SNI et certificat
        # sur le nom. Journal sans donnée personnelle : hôte, statut et durée.
        def request(request, url)
          uri = URI(url)
          address = safe_address(uri)
          request["Accept"] = "application/json"
          request["User-Agent"] = "Arc-Seuil-SSO/1"
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          # Adresse d'entité : sans proxy, connexion sur l'adresse vérifiée (Seuil::Http, mode :tenant).
          response = Seuil::Http.start(uri, mode: :tenant, address: address, use_ssl: true, open_timeout: TIMEOUT,
                                            read_timeout: TIMEOUT, write_timeout: TIMEOUT) { |connection| connection.request(request) }
          Rails.logger.info({ event: "sso.call", host: uri.host, status: response.code,
                              ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round }.to_json)
          response
        rescue *UNREACHABLE => e
          raise Unreachable, "fournisseur injoignable (#{e.class.name.demodulize})"
        end

        def safe_address(uri)
          return nil unless self.class.check_dns?

          addresses = Resolv.getaddresses(uri.host.to_s)
          raise Unreachable, "nom introuvable" if addresses.empty?

          ips = addresses.map { |address| WebhookEndpoint.normalize(address) }
          raise Unavailable, "adresse refusée" if ips.any? { |ip| ip.nil? || WebhookEndpoint.forbidden?(ip, SsoProvider.allow_private?) }

          ips.first.to_s
        end

        # La résolution DNS ne se coupe qu'en test (WebMock), jamais en production.
        def self.check_dns? = Rails.env.production? || Seuil.config.dig(:sso, :check_dns) != false
      end
    end
  end
end
