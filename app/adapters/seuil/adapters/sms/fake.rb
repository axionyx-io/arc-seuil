# frozen_string_literal: true

module Seuil
  module Adapters
    module Sms
      # Boîte d'envoi SMS en mémoire : celle de l'instance (`outbox`) et celle du processus (`Fake.deliveries`, comme
      # ActionMailer::Base.deliveries), puisque chaque job construit son propre adaptateur ; remise à zéro avant chaque
      # exemple (spec/support/adapters.rb).
      class Fake < Base
        LOCK = Mutex.new
        @deliveries = []

        class << self
          def deliveries = LOCK.synchronize { @deliveries.dup }
          def reset! = LOCK.synchronize { @deliveries = [] }
          def record(entry) = LOCK.synchronize { @deliveries << entry }
        end

        attr_reader :outbox

        def initialize(**)
          super()
          @outbox = []
        end

        def send_sms(to:, body:)
          number = checked!(to, body)
          ref = MessageRef.new(id: "S-#{SecureRandom.hex(4)}", to: number, status: "sent")
          @outbox << { ref: ref, body: body }
          self.class.record({ ref: ref, to: number, body: body })
          ref
        end

        def status(message_ref)
          known = @outbox.any? { |m| m[:ref].id == message_ref.id } || self.class.deliveries.any? { |m| m[:ref].id == message_ref.id }
          known ? message_ref : message_ref.with(status: "unknown")
        end

        def healthy?
          true
        end
      end
    end
  end
end
