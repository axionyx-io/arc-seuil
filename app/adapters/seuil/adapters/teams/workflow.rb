# frozen_string_literal: true

require "net/http"

module Seuil
  module Adapters
    module Teams
      # Teams par un flux « Workflows » (INT-10, contrat config/teams_contract.yml, à vérifier sur le tenant du client) :
      # POST de la carte adaptative et du destinataire vers l'URL du déclencheur (secret : elle porte sa signature).
      # Règles reprises des autres connecteurs : HTTPS exigé, hôte Microsoft attendu (*.logic.azure.com,
      # *.powerplatform.com, *.environment.api.powerplatform.com), aucune redirection, délai borné ; coupure, délai,
      # 5xx et 429 → Unavailable (reprise) ; autre réponse → Error. Journal : statut et durée, jamais l'URL, le
      # destinataire ni le texte. Contrat non confirmé → « unverified », jamais « real ».
      class Workflow < Base
        CONTRACT_PATH = Rails.root.join("config/teams_contract.yml")
        HOSTS = /\A([a-z0-9-]+\.)*(logic\.azure\.com|powerplatform\.com)\z/
        TRANSIENT = [ Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH,
                      Errno::ENETUNREACH, Errno::ETIMEDOUT, SocketError, OpenSSL::SSL::SSLError, EOFError ].freeze

        def self.contract
          @contract ||= YAML.safe_load_file(CONTRACT_PATH).deep_symbolize_keys.freeze
        end

        def initialize(config: Seuil.config[:teams], contract: self.class.contract, **)
          super()
          @config = config.to_h.symbolize_keys
          @contract = contract
          raise ArgumentError, "Teams : workflow_url manquant" if @config[:workflow_url].blank?

          @uri = URI(@config[:workflow_url].to_s)
          raise ArgumentError, "TEAMS_WORKFLOW_URL : HTTPS exigé" unless @uri.scheme == "https"
          raise ArgumentError, "TEAMS_WORKFLOW_URL : hôte Microsoft attendu" unless @uri.host.to_s.downcase.match?(HOSTS)
        end

        def verified? = @contract[:verified] == true

        def post(recipient:, text:)
          checked!(recipient, text)
          response = request(JSON.generate(payload(recipient, text)))
          code = response.code.to_i
          raise Unavailable, "Teams HTTP #{code}" if code >= 500 || code == 429
          raise Error, "Teams : redirection refusée (#{code})" if code.between?(300, 399)
          raise Error, "Teams HTTP #{code}" unless Array(@contract[:success_codes]).include?(code)

          MessageRef.new(id: response["x-ms-workflow-run-id"].presence || "teams-#{SecureRandom.hex(6)}", status: "sent")
        end

        # Aucune sonde sans effet n'existe sur un déclencheur de flux : la configuration seule est contrôlée.
        def healthy? = true

        private

        def payload(recipient, text)
          body = @contract[:body]
          card = { "$schema" => "http://adaptivecards.io/schemas/adaptive-card.json", "type" => "AdaptiveCard",
                   "version" => body[:card_version], "body" => [ { "type" => "TextBlock", "text" => text, "wrap" => true } ] }
          { body[:recipient_field] => recipient, "type" => body[:type],
            "attachments" => [ { "contentType" => body[:card_content_type], "content" => card } ] }
        end

        def request(json)
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          req = Net::HTTP::Post.new(@uri)
          req["Content-Type"] = "application/json"
          req.body = json
          timeout = (@config[:timeout] || 5).to_i
          response = Seuil::Http.start(@uri, mode: :operator, use_ssl: true, open_timeout: timeout, read_timeout: timeout) { |http| http.request(req) }
          log(response.code, started)
          response
        rescue *TRANSIENT => e
          log(e.class.name.demodulize, started)
          raise Unavailable, "Teams injoignable (#{e.class.name.demodulize})"
        end

        def log(status, started)
          Rails.logger.info({ event: "teams.call", status: status.to_s,
                              ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round }.to_json)
        end
      end
    end
  end
end
