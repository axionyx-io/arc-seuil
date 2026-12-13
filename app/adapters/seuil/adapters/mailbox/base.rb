# frozen_string_literal: true

module Seuil
  module Adapters
    module Mailbox
      # Boîte dédiée aux invitations (INT-11, VIS-15) : relevée en job (InboundInvitationsJob), jamais par une route
      # publique. Chaque message lu est rangé (archive), qu'il soit retenu ou non : il n'est jamais relu.
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end

        # Messages non lus, au plus `limit` : [référence, MIME brut].
        def unread(limit: 50)
          raise NotImplementedError
        end

        # Range un message traité (lu, déplacé hors de la boîte de réception).
        def archive(ref)
          raise NotImplementedError
        end

        def healthy?
          raise NotImplementedError
        end
      end
    end
  end
end
