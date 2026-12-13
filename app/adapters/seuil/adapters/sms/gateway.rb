# frozen_string_literal: true

require "net/http"

module Seuil
  module Adapters
    module Sms
      # Passerelle SMS réelle (INT-12) sur un contrat d'interface (config/sms_contract.yml ; par défaut l'API Messages de
      # Twilio, fournisseur à confirmer, Q6). Règles reprises d'Exos et d'UniFi : appelé seulement en job ; HTTPS
      # exigé ; délai borné ; aucune redirection suivie ; réseau injoignable, délai, 5xx ou 429 → Unavailable
      # (reprise) ; 401, 403 et autre 4xx → Error (refus définitif, code du fournisseur seulement). Le journal ne porte ni le
      # numéro, ni le texte, ni le message d'erreur du fournisseur (qui peut citer le numéro) : méthode, gabarit de
      # chemin, statut HTTP, durée. Contrat non confirmé → mode « unverified », jamais « real ».
      class Gateway < Base
        CONTRACT_PATH = Rails.root.join("config/sms_contract.yml")
        TRANSIENT = [ Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH,
                      Errno::ENETUNREACH, Errno::ETIMEDOUT, SocketError, OpenSSL::SSL::SSLError, EOFError ].freeze
        AUTH_SCHEMES = %w[basic bearer header].freeze

        def self.contract
          @contract ||= Seuil::Http::Verbs.load_contract(CONTRACT_PATH)
        end

        # Compte de l'entité (Tenant#sms_gateway_override) par-dessus celui de la plateforme : compte, jeton, expéditeur ;
        # adresse, délai et indicatifs restent ceux de la plateforme. Sans compte propre : celui de la plateforme.
        def self.tenant_options(tenant)
          override = tenant.respond_to?(:sms_gateway_override) && tenant.sms_gateway_override
          override ? { config: Seuil.config[:sms_gateway].to_h.symbolize_keys.merge(override) } : {}
        end

        # timeout : délai court imposé par l'appelant (alerte d'évacuation, URG-07), à la place du réglage.
        def initialize(config: Seuil.config[:sms_gateway], contract: self.class.contract, timeout: nil, **)
          super()
          @config = config.to_h.symbolize_keys
          @config[:timeout] = timeout if timeout
          @contract = Seuil::Http::Verbs.check_contract!(contract, source: self.class::CONTRACT_PATH) # verbe hors liste : refusé ici
          %i[base_url token sender].each { |key| raise ArgumentError, "passerelle SMS : #{key} manquant" if @config[key].blank? }
          raise ArgumentError, "SMS_GATEWAY_BASE_URL : HTTPS exigé" unless URI(@config[:base_url].to_s).scheme == "https"
          raise ArgumentError, "passerelle SMS : schéma d'authentification inconnu" unless AUTH_SCHEMES.include?(@contract.dig(:auth, :scheme).to_s)
          raise ArgumentError, "passerelle SMS : account manquant" if @contract.dig(:auth, :scheme) == "basic" && @config[:account].blank?
        end

        def verified? = @contract[:verified] == true

        def send_sms(to:, body:)
          number = checked!(to, body, default_country_code: @config[:default_country_code],
                                    allowed_codes: @config[:allowed_country_codes].presence || PhoneNumber.allowed_codes)
          fields = @contract.dig(:send, :fields)
          data = call(@contract[:send], body: { fields[:to] => number, fields[:from] => @config[:sender], fields[:body] => body.to_s })
          id = data[@contract.dig(:send, :id_field).to_s].presence || raise(Error, "passerelle SMS : réponse sans identifiant")
          MessageRef.new(id: id.to_s, to: number, status: mapped(data[@contract.dig(:send, :status_field).to_s], default: "queued"))
        end

        def status(message_ref)
          data = call(@contract[:status], params: { id: message_ref.id })
          message_ref.with(status: mapped(data[@contract.dig(:status, :status_field).to_s]))
        rescue Error => e
          raise if e.is_a?(Unavailable)

          message_ref.with(status: "unknown")
        end

        def healthy?
          call(@contract[:health])
          true
        rescue Error
          false
        end

        private

        def mapped(provider_status, default: "unknown")
          return default if provider_status.blank?

          @contract[:statuses].find { |_, list| Array(list).include?(provider_status.to_s) }&.first&.to_s || "unknown"
        end

        def call(endpoint, params: {}, body: nil)
          values = { account: @config[:account] }.merge(params).transform_values { |v| ERB::Util.url_encode(v.to_s) }
          response = request(endpoint, format(endpoint[:path], **values), body)
          code = response.code.to_i
          raise Unavailable, "passerelle SMS HTTP #{code}" if code >= 500 || code == 429
          # Jeton refusé : réglage à corriger, pas une panne passagère (revue sécurité du 13/11, LOW-2) ; pas de reprise.
          raise Error, "passerelle SMS : authentification refusée (HTTP #{code})" if code == 401 || code == 403
          raise Error, "passerelle SMS : redirection refusée (#{code})" if code.between?(300, 399)
          raise Error, "passerelle SMS HTTP #{code}#{provider_code(response)}" unless code.between?(200, 299)

          response.body.present? ? JSON.parse(response.body) : {}
        rescue JSON::ParserError
          raise Error, "passerelle SMS : réponse illisible"
        end

        # Code d'erreur du fournisseur (21211 « numéro invalide » chez Twilio…), jamais son message.
        def provider_code(response)
          code = JSON.parse(response.body.to_s)[@contract.dig(:send, :error_code_field).to_s] rescue nil # rubocop:disable Style/RescueModifier
          code.to_s.match?(/\A[A-Za-z0-9_.-]{1,32}\z/) ? " (code #{code})" : ""
        end

        def request(endpoint, path, body)
          base = @config[:base_url].to_s
          uri = URI.join(base.end_with?("/") ? base : "#{base}/", path.delete_prefix("/"))
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          request = Seuil::Http::Verbs.request_class(endpoint[:method]).new(uri)
          request["Accept"] = "application/json"
          authenticate(request)
          if body
            if endpoint[:encoding].to_s == "json"
              request["Content-Type"] = "application/json"
              request.body = JSON.generate(body)
            else
              request.set_form_data(body)
            end
          end
          response = Seuil::Http.start(uri, mode: :operator, use_ssl: true, open_timeout: @config[:timeout],
                                            read_timeout: @config[:timeout]) { |http| http.request(request) }
          log(endpoint, response.code, started)
          response
        rescue *TRANSIENT => e
          log(endpoint, e.class.name.demodulize, started)
          raise Unavailable, "passerelle SMS injoignable (#{e.class.name.demodulize})"
        end

        def authenticate(request)
          case @contract.dig(:auth, :scheme).to_s
          when "basic" then request.basic_auth(@config[:account].to_s, @config[:token].to_s)
          when "bearer" then request["Authorization"] = "Bearer #{@config[:token]}"
          else request[@contract.dig(:auth, :header_name).to_s] = @config[:token].to_s
          end
        end

        def log(endpoint, status, started)
          Rails.logger.info({ event: "sms.call", method: endpoint[:method].to_s.upcase, path: endpoint[:path], status: status.to_s,
                              ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round }.to_json)
        end
      end
    end
  end
end
