# frozen_string_literal: true

module Seuil
  module Adapters
    module Mailbox
      # Aucune boîte des invitations reliée (« none », INT-11) : défaut en production quand SEUIL_MAILBOX_ADAPTER n'est pas
      # réglé. Rien n'est relevé ; la pré-annonce par Outlook est simplement inactive. Affiché « non relié ».
      class None < Base
        def initialize(**)
          super()
        end

        def unread(limit: 50) = []

        def archive(_ref)
          raise Error, "boîte des invitations non reliée"
        end

        def healthy? = false

        def unlinked? = true
      end
    end
  end
end
