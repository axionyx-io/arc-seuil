# frozen_string_literal: true

require "mail"
require "net/http"

module Seuil
  module Adapters
    module Messaging
      # Microsoft 365 par l'API Graph (INT-03, Q-L2-11) : application Entra en mode « application » (client
      # credentials), permission Mail.Send limitée à la boîte d'envoi par une stratégie d'accès d'application ;
      # POST /v1.0/users/{boîte}/sendMail avec le message MIME complet en base64 (pièces jointes et images en ligne
      # conservées). Réponse 202 sans identifiant : la référence est le Message-ID du message.
      # Erreurs : 429, 5xx et coupures réseau → Unavailable (relance) ; autre 4xx → Rejected (sans relance) ; 401 →
      # nouveau jeton, une fois. Au-delà de 4 Mo, repli sans les pièces jointes facultatives. Journal sans donnée
      # personnelle : statut et durée seulement.
      class Microsoft365 < Base
        TOKEN_URL = "https://login.microsoftonline.com/%<tenant>s/oauth2/v2.0/token"
        SEND_URL = "https://graph.microsoft.com/v1.0/users/%<mailbox>s/sendMail"
        TRANSIENT = [ Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH,
                      Errno::ENETUNREACH, Errno::ETIMEDOUT, Errno::EPIPE, SocketError, OpenSSL::SSL::SSLError, EOFError ].freeze
        # Taille maximale d'une requête sendMail documentée par Microsoft (4 Mo, corps base64 compris).
        MAX_REQUEST_BYTES = 4 * 1024 * 1024

        def initialize(config: Seuil.config[:microsoft365], **)
          super()
          @config = config.to_h.symbolize_keys
          %i[tenant_id client_id client_secret mailbox].each do |key|
            raise ArgumentError, "Microsoft 365 : #{key} manquant" if @config[key].blank?
          end
        end

        def deliver(mail, retried: false)
          raise Error, "destinataire manquant" if Array(mail.to).empty?

          mail.from ||= @config[:mailbox]
          response = post(format(SEND_URL, mailbox: ERB::Util.url_encode(@config[:mailbox])), Base64.strict_encode64(fitting_mime(mail)),
                          "Content-Type" => "text/plain", "Authorization" => "Bearer #{token}")
          if response.code == "401" && !retried
            @token = nil
            return deliver(mail, retried: true)
          end
          check!(response, "Graph")
          MessageRef.new(id: mail.message_id, to: Array(mail.to), status: "sent")
        end

        def status(message_ref)
          message_ref
        end

        def healthy?
          token.present?
        rescue Error
          false
        end

        private

        # Repli (G5 PC2) : au-delà de la limite de Graph, le message part sans ses pièces jointes facultatives (plans,
        # règlements à lire, documents) mais avec ses images en ligne (QR) et son invitation .ics ; s'il reste trop
        # lourd, refus définitif explicite. Le message est relu depuis sa forme MIME : les références cid restent justes.
        def fitting_mime(mail)
          raw = mail.to_s
          return raw if base64_size(raw) <= MAX_REQUEST_BYTES

          slim = Mail.new(raw)
          prune_optional_attachments(slim)
          raw = slim.to_s
          Rails.logger.info({ event: "microsoft365.slimmed", bytes: raw.bytesize }.to_json)
          raise Rejected, "Graph : message trop lourd (> 4 Mo)" if base64_size(raw) > MAX_REQUEST_BYTES

          raw
        end

        def prune_optional_attachments(part)
          part.parts.delete_if { |child| child.attachment? && !child.inline? && child.mime_type != "text/calendar" }
          part.parts.each { |child| prune_optional_attachments(child) if child.multipart? }
        end

        def base64_size(raw) = ((raw.bytesize + 2) / 3) * 4

        def token
          @token ||= begin
            form = URI.encode_www_form(client_id: @config[:client_id], client_secret: @config[:client_secret], grant_type: "client_credentials",
                                       scope: "https://graph.microsoft.com/.default")
            response = post(format(TOKEN_URL, tenant: ERB::Util.url_encode(@config[:tenant_id])), form,
                            "Content-Type" => "application/x-www-form-urlencoded")
            check!(response, "Entra")
            JSON.parse(response.body).fetch("access_token")
          rescue JSON::ParserError, KeyError
            raise Unavailable, "Entra : jeton illisible"
          end
        end

        def check!(response, service)
          code = response.code.to_i
          return if code.between?(200, 299)
          raise Unavailable, "#{service} HTTP #{code}" if code == 429 || code >= 500 || code == 401

          raise Rejected, "#{service} HTTP #{code}"
        end

        def post(url, body, headers)
          uri = URI(url)
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          request = Net::HTTP::Post.new(uri)
          headers.each { |name, value| request[name] = value }
          request.body = body
          response = Seuil::Http.start(uri, mode: :operator, use_ssl: true, open_timeout: @config.fetch(:timeout, 10),
                                            read_timeout: @config.fetch(:timeout, 10)) { |http| http.request(request) }
          Rails.logger.info({ event: "microsoft365.call", host: uri.host, status: response.code,
                              ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round }.to_json)
          response
        rescue *TRANSIENT => e
          raise Unavailable, "Microsoft 365 injoignable (#{e.class.name.demodulize})"
        end
      end
    end
  end
end
