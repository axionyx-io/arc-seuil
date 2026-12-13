# frozen_string_literal: true

require "net/http"

module Seuil
  module Adapters
    module Intranet
      # Webhook vers l'intranet du client (INT-05) : POST {url} à la publication, DELETE {url}/{id} au retrait.
      # Sécurité (plan du lot 2, §4.5) :
      # - HTTPS seulement (sauf SEUIL_INTRANET_WEBHOOK_INSECURE=true, réservé aux tests locaux) ; hôte éventuellement
      #   restreint à une liste (SEUIL_INTRANET_WEBHOOK_ALLOWED_HOSTS) ; aucune redirection suivie (3xx = erreur) ;
      # - signature HMAC-SHA256 de « horodatage.MÉTHODE.chemin.corps » (X-Seuil-Signature) et horodatage UNIX
      #   (X-Seuil-Timestamp) : l'intranet vérifie la signature et refuse un horodatage de plus de 5 minutes ; méthode et
      #   chemin signés, un DELETE capturé ne peut pas être rejoué contre un autre identifiant (docs/installation.md).
      # Le flux d'annonces, lui, est servi par /api/v1/announcements depuis la base.
      class Webhook < Fake
        SIGNATURE_HEADER = "X-Seuil-Signature"
        # Coupures et délais réseau : passagers, donc repris par IntranetSyncJob (un retrait d'annonce ne reste pas
        # publié pour une connexion coupée).
        TRANSIENT = [ SocketError, Timeout::Error, OpenSSL::SSL::SSLError, EOFError, Errno::ECONNREFUSED, Errno::ECONNRESET,
                      Errno::EHOSTUNREACH, Errno::ENETUNREACH, Errno::ETIMEDOUT, Errno::EPIPE ].freeze
        TIMESTAMP_HEADER = "X-Seuil-Timestamp"

        def initialize(url: ENV.fetch("SEUIL_INTRANET_WEBHOOK_URL", nil), secret: ENV.fetch("SEUIL_INTRANET_WEBHOOK_SECRET", nil),
                       allowed_hosts: ENV.fetch("SEUIL_INTRANET_WEBHOOK_ALLOWED_HOSTS", ""),
                       insecure: ENV.fetch("SEUIL_INTRANET_WEBHOOK_INSECURE", "false") == "true", **)
          super()
          raise ArgumentError, "SEUIL_INTRANET_WEBHOOK_URL et _SECRET requis" if url.blank? || secret.blank?

          @url = URI(url)
          raise ArgumentError, "webhook intranet : HTTPS exigé" unless @url.scheme == "https" || insecure

          hosts = allowed_hosts.to_s.split(",").map { |h| h.strip.downcase }.reject(&:empty?)
          raise ArgumentError, "webhook intranet : hôte non autorisé" if hosts.any? && !hosts.include?(@url.host.to_s.downcase)

          @secret = secret
        end

        def self.signature(secret, timestamp, method, path, body)
          "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{timestamp}.#{method}.#{path}.#{body}")}"
        end

        def publish(announcement)
          ref = super
          request(Net::HTTP::Post.new(@url), JSON.generate(announcement.to_h))
          ref
        end

        def unpublish(publication_ref)
          target = @url.dup
          target.path = "#{@url.path.delete_suffix('/')}/#{ERB::Util.url_encode(publication_ref.id)}" # query conservée
          request(Net::HTTP::Delete.new(target), "")
          super
        end

        def healthy?
          Socket.tcp(@url.host, @url.port, connect_timeout: 3, &:close)
          true
        rescue StandardError
          false
        end

        private

        def request(req, body)
          timestamp = Time.current.to_i.to_s
          req["Content-Type"] = "application/json"
          req[TIMESTAMP_HEADER] = timestamp
          req[SIGNATURE_HEADER] = self.class.signature(@secret, timestamp, req.method, req.path, body)
          req.body = body
          response = Seuil::Http.start(@url, mode: :operator, open_timeout: 5, read_timeout: 10) { |http| http.request(req) }
          raise Error, "intranet : redirection refusée (#{response.code})" if response.is_a?(Net::HTTPRedirection)
          raise Unavailable, "intranet a répondu #{response.code}" unless response.is_a?(Net::HTTPSuccess)

          response
        rescue *TRANSIENT => e
          raise Unavailable, e.class.name.demodulize
        end
      end
    end
  end
end
