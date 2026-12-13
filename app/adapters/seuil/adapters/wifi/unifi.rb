# frozen_string_literal: true

require "net/http"

module Seuil
  module Adapters
    module Wifi
      # Contrôleur Wi-Fi UniFi (INT-04, Q2 ; revue du 12/11, T10) : un BON D'ACCÈS hotspot par passage, valable pour la
      # durée de la visite, un seul appareil, par l'Integration API de l'application UniFi Network (clé d'API). Le réseau
      # invité est ouvert, avec le portail du contrôleur : le QR WIFI: est « nopass » et le code du bon se saisit sur le
      # portail. Chemins et champs : config/unifi_contract.yml, CONTRAT À VÉRIFIER (verified: false) tant que la console
      # du client ne l'a pas confirmé ; l'écran dit alors « contrat NON vérifié », jamais « réel ». Règles comme Exos :
      # appelé seulement en job ; HTTPS exigé ; délai borné ; réseau injoignable, délai, 5xx, 429 ou 401 → Unavailable ;
      # autre 4xx → Error ; journal sans donnée personnelle (méthode, gabarit de chemin, statut, durée), jamais le code.
      # Révocation : le bon est supprimé (il ne sert plus) ; un appareil déjà connecté garde l'accès jusqu'à l'échéance
      # du bon, limite du contrôleur écrite ici.
      class Unifi < Base
        CONTRACT_PATH = Rails.root.join("config/unifi_contract.yml")
        TRANSIENT = [ Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH,
                      SocketError, OpenSSL::SSL::SSLError, EOFError ].freeze

        def self.contract
          @contract ||= Seuil::Http::Verbs.load_contract(CONTRACT_PATH)
        end

        def initialize(config: Seuil.config[:unifi], contract: self.class.contract, **)
          super()
          @config = config.to_h.symbolize_keys
          @contract = Seuil::Http::Verbs.check_contract!(contract, source: self.class::CONTRACT_PATH) # verbe hors liste : refusé ici
          %i[base_url api_key site_id ssid].each { |key| raise ArgumentError, "UniFi : #{key} manquant" if @config[key].blank? }
          raise ArgumentError, "UNIFI_BASE_URL : HTTPS exigé" unless URI(@config[:base_url].to_s).scheme == "https"
        end

        # Contrat non confirmé (config/unifi_contract.yml) : jamais « réel » à l'écran ni dans l'audit.
        def verified? = @contract[:verified] == true

        def create_guest(label:, valid_from:, valid_until:)
          raise Error, "période invalide" if valid_until <= valid_from

          fields = @contract.dig(:vouchers, :fields)
          minutes = ((valid_until - valid_from) / 60.0).ceil
          body = { fields[:count] => 1, fields[:name] => label.to_s, fields[:minutes] => minutes, fields[:guests] => 1 }
          data = call(@contract.dig(:vouchers, :create), body: body)
          voucher = Array(data[@contract.dig(:vouchers, :list_field)]).first || raise(Error, "UniFi : aucun bon rendu")
          Credential.new(external_id: voucher.fetch(@contract.dig(:vouchers, :id_field)).to_s, ssid: @config[:ssid], username: "-",
                         password: voucher.fetch(@contract.dig(:vouchers, :code_field)).to_s, valid_from: valid_from,
                         valid_until: valid_until, auth: "voucher")
        rescue KeyError
          raise Error, "UniFi : réponse sans identifiant ni code de bon"
        end

        def revoke_guest(external_id)
          call(@contract.dig(:vouchers, :delete), params: { voucher_id: external_id })
          true
        rescue Error => e
          raise if e.is_a?(Unavailable)

          false # bon déjà supprimé ou expiré côté contrôleur
        end

        def healthy?
          call(@contract[:health])
          true
        rescue Error
          false
        end

        private

        def call(endpoint, params: {}, body: nil)
          values = { site_id: @config[:site_id] }.merge(params).transform_values { |v| ERB::Util.url_encode(v.to_s) }
          response = request(endpoint[:method], format(endpoint[:path], **values), body, template: endpoint[:path])
          code = response.code.to_i
          raise Unavailable, "UniFi HTTP #{code}" if code >= 500 || code == 429 || code == 401
          raise Error, "UniFi HTTP #{code} (#{endpoint[:path]})" unless code.between?(200, 299)

          response.body.present? ? JSON.parse(response.body) : {}
        rescue JSON::ParserError
          raise Error, "UniFi : réponse illisible"
        end

        def request(method, path, body, template:)
          base = @config[:base_url].to_s
          uri = URI.join(base.end_with?("/") ? base : "#{base}/", path.delete_prefix("/"))
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          request = Seuil::Http::Verbs.request_class(method).new(uri)
          request["Accept"] = "application/json"
          request[@contract.dig(:auth, :api_key_header)] = @config[:api_key].to_s
          if body
            request["Content-Type"] = "application/json"
            request.body = JSON.generate(body)
          end
          response = Seuil::Http.start(uri, mode: :operator, use_ssl: true, open_timeout: @config[:timeout],
                                            read_timeout: @config[:timeout]) { |http| http.request(request) }
          log(method, template, response.code, started)
          response
        rescue *TRANSIENT => e
          log(method, template, e.class.name.demodulize, started)
          raise Unavailable, "UniFi injoignable (#{e.class.name.demodulize})"
        end

        def log(method, template, status, started)
          Rails.logger.info({ event: "unifi.call", method: method.to_s.upcase, path: template, status: status.to_s,
                              ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round }.to_json)
        end
      end
    end
  end
end
