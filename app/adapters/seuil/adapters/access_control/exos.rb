# frozen_string_literal: true

require "net/http"

module Seuil
  module Adapters
    module AccessControl
      # Connecteur dormakaba Exos 9300 (INT-02), par son API REST. Les chemins et noms de champs viennent de
      # config/exos_contract.yml, CONTRAT SUPPOSÉ tant que la documentation dormakaba n'est pas fournie (Q1) : ce
      # fichier se corrige sans toucher au code. Règles fixes :
      # - appelé seulement en job (BadgeSyncJob) ; délai borné ; réseau injoignable, délai, 5xx ou 429 → Unavailable
      #   (file de reprise) ; autre 4xx → Error ; 401 → nouvelle connexion, une fois ;
      # - journal sans donnée personnelle : méthode, gabarit de chemin, statut HTTP, durée ;
      # - `simulated?` vrai quand EXOS_SIMULATOR=true (simulateur fourni) : badges « exos-simulator » ; contrat non
      #   vérifié (verified: false) contre un Exos réel : badges « exos-unverified » ; l'écran ne dit jamais « connecté »
      #   ni « réel » tant que le contrat n'est pas confirmé par la documentation dormakaba.
      class Exos < Base
        CONTRACT_PATH = Rails.root.join("config/exos_contract.yml")
        TRANSIENT = [ Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH,
                      SocketError, OpenSSL::SSL::SSLError, EOFError ].freeze

        def self.contract
          @contract ||= Seuil::Http::Verbs.load_contract(CONTRACT_PATH)
        end

        def initialize(config: Seuil.config[:exos], contract: self.class.contract, **)
          super()
          @config = config.to_h.symbolize_keys
          @contract = Seuil::Http::Verbs.check_contract!(contract, source: self.class::CONTRACT_PATH) # verbe hors liste : refusé ici
          raise ArgumentError, "EXOS_BASE_URL manquant" if @config[:base_url].blank?
          # Clé d'API, mot de passe de service et jeton circulent : HTTPS exigé, sauf contre le simulateur fourni.
          raise ArgumentError, "EXOS_BASE_URL : HTTPS exigé" unless URI(@config[:base_url].to_s).scheme == "https" || simulated?
        end

        def simulated?
          @config[:simulator] == true
        end

        def contract_verified?
          @contract[:verified] == true
        end

        # Contrat supposé (config/exos_contract.yml, verified: false) : jamais « réel » à l'écran ni dans l'audit.
        def verified? = contract_verified?

        def create_person(first_name:, last_name:, company: nil)
          fields = @contract.dig(:persons, :fields)
          body = { fields[:first_name] => first_name.to_s, fields[:last_name] => last_name.to_s,
                   fields[:company] => company.to_s.presence, fields[:person_type] => @config[:person_type] }.compact
          data = call(@contract.dig(:persons, :create), body: body)
          Person.new(external_ref: data.fetch(@contract.dig(:persons, :id_field)).to_s, first_name: first_name, last_name: last_name,
                     company: company)
        end

        def issue_badge(person_ref, access_profile:, valid_until:)
          fields = @contract.dig(:media, :fields)
          body = { fields[:valid_to] => valid_until.utc.iso8601, fields[:profile] => access_profile.to_s,
                   fields[:profile_type] => "Profile", fields[:applicability] => "Visitor" }
          data = call(@contract.dig(:media, :issue), params: { person_id: person_ref }, body: body)
          to_badge(data, access_profile)
        end

        def revoke_badge(badge_ref)
          call(@contract.dig(:media, :revoke), params: { token_id: badge_ref.external_ref })
          badge_ref.with(status: "revoked")
        end

        def status(badge_ref)
          to_badge(call(@contract.dig(:media, :show), params: { token_id: badge_ref.external_ref }), badge_ref.access_profile)
        end

        def healthy?
          call(@contract[:health])
          true
        rescue Error
          false
        end

        private

        def to_badge(data, profile)
          active = data[@contract.dig(:media, :status_field)].to_s == @contract.dig(:media, :active_status)
          BadgeRef.new(external_ref: data.fetch(@contract.dig(:media, :id_field)).to_s, access_profile: profile,
                       issued_at: Time.current, status: active ? "active" : "revoked")
        end

        def call(endpoint, params: {}, body: nil, retried: false)
          path = format(endpoint[:path], **params.transform_values { |v| ERB::Util.url_encode(v.to_s) })
          response = request(endpoint[:method], path, body, token: token, template: endpoint[:path])
          if response.code == "401" && !retried
            @token = nil
            return call(endpoint, params: params, body: body, retried: true)
          end
          handle(response, endpoint)
        end

        def handle(response, endpoint)
          code = response.code.to_i
          raise Unavailable, "Exos HTTP #{code}" if code >= 500 || code == 429 || code == 401
          raise Error, "Exos HTTP #{code} (#{endpoint[:path]})" unless code.between?(200, 299)

          response.body.present? ? JSON.parse(response.body) : {}
        rescue JSON::ParserError
          raise Error, "Exos : réponse illisible"
        end

        def token
          @token ||= begin
            login = @contract.dig(:auth, :login)
            response = request(login[:method], login[:path], { username: @config[:username], password: @config[:password],
                                                               tenantId: @config[:tenant_id] }, token: nil, template: login[:path])
            handle(response, login).fetch(@contract.dig(:auth, :token_field)) { raise Error, "Exos : jeton absent" }
          end
        end

        def request(method, path, body, token:, template:)
          uri = URI.join(@config[:base_url].to_s.end_with?("/") ? @config[:base_url] : "#{@config[:base_url]}/", path.delete_prefix("/"))
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          request = Seuil::Http::Verbs.request_class(method).new(uri)
          request["Accept"] = "application/json"
          request[@contract.dig(:auth, :api_key_header)] = @config[:api_key].to_s if @config[:api_key].present?
          request["Authorization"] = "Bearer #{token}" if token
          if body
            request["Content-Type"] = "application/json"
            request.body = JSON.generate(body)
          end
          response = Seuil::Http.start(uri, mode: :operator, open_timeout: @config[:timeout],
                                            read_timeout: @config[:timeout]) { |http| http.request(request) }
          log(method, template, response.code, started)
          response
        rescue *TRANSIENT => e
          log(method, template, e.class.name.demodulize, started)
          raise Unavailable, "Exos injoignable (#{e.class.name.demodulize})"
        end

        # Aucune donnée personnelle : gabarit de chemin du contrat (sans identifiant), statut, durée.
        def log(method, template, status, started)
          Rails.logger.info({ event: "exos.call", method: method.to_s.upcase, path: template, status: status.to_s,
                              ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round,
                              simulated: simulated? }.to_json)
        end
      end
    end
  end
end
