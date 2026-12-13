# frozen_string_literal: true

module Seuil
  module Adapters
    module Mailbox
      # Boîte simulée : messages déposés par les specs (Fake.deliver!), en mémoire du processus.
      class Fake < Base
        LOCK = Mutex.new
        @inbox = {}

        class << self
          def deliver!(raw) = LOCK.synchronize { @inbox["M-#{SecureRandom.hex(4)}"] = raw.to_s }
          def inbox = LOCK.synchronize { @inbox.dup }
          def reset! = LOCK.synchronize { @inbox = {} }
          def remove(ref) = LOCK.synchronize { @inbox.delete(ref) }
        end

        def initialize(**)
          super()
        end

        def unread(limit: 50) = self.class.inbox.first(limit)
        def archive(ref) = self.class.remove(ref) && true
        def healthy? = true
      end
    end
  end
end
