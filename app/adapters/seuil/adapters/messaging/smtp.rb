# frozen_string_literal: true

require "net/smtp"

module Seuil
  module Adapters
    module Messaging
      # SMTP (serveur interne ou relais) : remise par la méthode de livraison configurée dans Action Mailer
      # (config/environments). Rejets synchrones (INT-03, Q-L2-12) : 5xx → Rejected (sans relance), 4xx et réseau →
      # Unavailable (relance). Les accusés de non-remise asynchrones ne sont pas suivis au lot 2.
      class Smtp < Base
        # Pannes passagères du relais : relance, puis transport de secours (NotificationDeliveryJob). Toute coupure
        # réseau en fait partie (connexion coupée, hôte ou réseau injoignable, TLS, fin de flux) : sans elle, l'e-mail
        # finissait en échec définitif à la première coupure, sans relance ni secours (résilience, 14/11/2026).
        TRANSIENT = [ Net::SMTPServerBusy, Net::SMTPUnknownError, Net::OpenTimeout,
                      Net::ReadTimeout, Net::WriteTimeout, Timeout::Error, Errno::ECONNREFUSED, Errno::ECONNRESET,
                      Errno::ECONNABORTED, Errno::EHOSTUNREACH, Errno::ENETUNREACH, Errno::ETIMEDOUT, Errno::EPIPE,
                      SocketError, OpenSSL::SSL::SSLError, EOFError, IOError ].freeze

        # Refus d'authentification : un seul essai réel par quart d'heure et par processus de tâches (quelques essais par
        # heure vers le relais, jamais une rafale qui verrouille son compte) ; les envois de la fenêtre échouent aussitôt,
        # sans contacter le relais, et sont relancés plus tard (NotificationDeliveryJob::AUTH_RETRY_WAITS).
        AUTH_CIRCUIT = "messaging:smtp-auth"
        AUTH_COOLDOWN = 15 * 60

        def initialize(delivery_method: ActionMailer::Base.delivery_method, **)
          super()
          @delivery_method = delivery_method
        end

        def deliver(mail)
          raise Error, "destinataire manquant" if Array(mail.to).empty?

          Seuil::CircuitBreaker.call(AUTH_CIRCUIT, errors: [ Misconfigured ], threshold: 1, cooldown: AUTH_COOLDOWN) { transmit(mail) }
        end

        def status(message_ref)
          message_ref
        end

        def healthy?
          settings = ActionMailer::Base.smtp_settings
          return true if @delivery_method != :smtp

          Socket.tcp(settings[:address], settings[:port], connect_timeout: 3, &:close)
          true
        rescue StandardError
          false
        end

        private

        def transmit(mail)
          settings_reader = :"#{@delivery_method}_settings"
          settings = ActionMailer::Base.respond_to?(settings_reader) ? ActionMailer::Base.public_send(settings_reader) : {}
          mail.delivery_method(@delivery_method, settings || {})
          mail.deliver
          MessageRef.new(id: mail.message_id, to: Array(mail.to), status: "sent")
        rescue Net::SMTPAuthenticationError => e
          misconfigured!(e)
        rescue Net::SMTPFatalError, Net::SMTPSyntaxError => e
          raise Rejected, "SMTP #{e.message.to_s[/\A\d{3}/] || 'refus'}" # code seulement : jamais l'adresse
        rescue *TRANSIENT, Net::SMTPError => e
          raise Unavailable, "SMTP #{e.message.to_s[/\A\d{3}/] || e.class.name.demodulize}" # code ou classe : jamais l'adresse
        end

        # Alerte d'exploitation au premier refus (le coupe-circuit retient les suivants 15 min) : journal et audit, avec
        # le code seulement (jamais l'identifiant ni le mot de passe du compte).
        def misconfigured!(error)
          code = error.message.to_s[/\A\d{3}/] || "authentification"
          Rails.logger.error({ event: "messaging.misconfigured", transport: "smtp", code: code }.to_json)
          begin
            Seuil::Audit.record("messaging.misconfigured", actor: "messaging", after: { "transport" => "smtp", "code" => code })
          rescue ActiveRecord::ActiveRecordError => e
            Rails.logger.error({ event: "audit.write_failed", action: "messaging.misconfigured", error: e.class.name }.to_json)
          end
          raise Misconfigured, "SMTP #{code}"
        end
      end
    end
  end
end
