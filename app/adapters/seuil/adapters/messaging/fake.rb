# frozen_string_literal: true

module Seuil
  module Adapters
    module Messaging
      # Messagerie en mémoire : conserve les messages remis, peut marquer un rejet (bounce!).
      class Fake < Base
        attr_reader :deliveries

        def initialize(**)
          super()
          @deliveries = []
          @bounced = Set.new
        end

        def deliver(mail)
          raise Error, "destinataire manquant" if Array(mail.to).empty?

          ref = MessageRef.new(id: mail.message_id.presence || "M-#{SecureRandom.hex(4)}", to: Array(mail.to), status: "sent")
          @deliveries << { ref: ref, subject: mail.subject, body: mail.body.to_s }
          ref
        end

        def bounce!(message_ref)
          @bounced << message_ref.id
        end

        def status(message_ref)
          return message_ref.with(status: "bounced") if @bounced.include?(message_ref.id)

          @deliveries.any? { |d| d[:ref].id == message_ref.id } ? message_ref : message_ref.with(status: "unknown")
        end

        def healthy?
          true
        end
      end
    end
  end
end
