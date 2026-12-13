# frozen_string_literal: true

module Seuil
  module Adapters
    module Teams
      # Teams simulé : messages gardés en mémoire du processus (Fake.deliveries), remis à zéro avant chaque exemple.
      class Fake < Base
        LOCK = Mutex.new
        @deliveries = []

        class << self
          def deliveries = LOCK.synchronize { @deliveries.dup }
          def reset! = LOCK.synchronize { @deliveries = [] }
          def record(entry) = LOCK.synchronize { @deliveries << entry }
        end

        def initialize(**)
          super()
        end

        def post(recipient:, text:)
          checked!(recipient, text)
          ref = MessageRef.new(id: "T-#{SecureRandom.hex(4)}", status: "sent")
          self.class.record({ ref: ref, recipient: recipient, text: text })
          ref
        end

        def healthy? = true
      end
    end
  end
end
