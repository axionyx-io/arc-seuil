# frozen_string_literal: true

require "net/imap"

module Seuil
  module Adapters
    module Mailbox
      # Boîte dédiée relevée en IMAP (INT-11) : TLS exigé (993, certificat vérifié), compte de service propre à la boîte,
      # messages NON LUS du dossier de réception, au plus 50 par relève et 2 Mo chacun ; chaque message traité est marqué
      # lu puis déplacé dans le dossier d'archive (créé au besoin). Protocole normalisé (RFC 9051) : pas de contrat
      # supposé ; le compte de test reste à fournir (boîte dédiée, pièce extérieure). Journal sans adresse ni objet.
      class Imap < Base
        TRANSIENT = [ Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH,
                      Errno::ETIMEDOUT, SocketError, OpenSSL::SSL::SSLError, EOFError, Net::IMAP::ByeResponseError ].freeze
        MAX_BYTES = 2 * 1024 * 1024

        def initialize(config: Seuil.config[:invitations], **)
          super()
          @config = config.to_h.symbolize_keys
          %i[imap_host imap_user imap_password address].each { |key| raise ArgumentError, "boîte des invitations : #{key} manquant" if @config[key].blank? }
        end

        def unread(limit: 50)
          session do |imap|
            imap.select(@config[:imap_folder].presence || "INBOX")
            uids = imap.uid_search([ "UNSEEN", "SMALLER", MAX_BYTES ]).first(limit)
            next [] if uids.empty?

            imap.uid_fetch(uids, "BODY.PEEK[]").to_a.map { |data| [ data.attr["UID"].to_s, data.attr["BODY[]"].to_s ] }
          end
        end

        def archive(ref)
          session do |imap|
            imap.select(@config[:imap_folder].presence || "INBOX")
            target = @config[:imap_archive].presence || "Seuil-traite"
            imap.create(target) unless imap.list("", target)&.any?
            imap.uid_store(ref.to_i, "+FLAGS", [ :Seen ])
            imap.uid_move(ref.to_i, target)
          end
          true
        end

        def healthy?
          session { |imap| imap.noop }
          true
        rescue Error
          false
        end

        private

        def session
          imap = Net::IMAP.new(@config[:imap_host], port: (@config[:imap_port] || 993).to_i, ssl: { verify_mode: OpenSSL::SSL::VERIFY_PEER },
                                                    open_timeout: 5, idle_response_timeout: 5) # panne = retard, jamais une file bloquée
          imap.login(@config[:imap_user], @config[:imap_password])
          yield imap
        rescue Net::IMAP::NoResponseError => e
          raise Error, "IMAP refusé (#{e.class.name.demodulize})"
        rescue *TRANSIENT => e
          raise Unavailable, "IMAP injoignable (#{e.class.name.demodulize})"
        ensure
          begin
            imap&.logout
            imap&.disconnect
          rescue StandardError
            nil
          end
        end
      end
    end
  end
end
