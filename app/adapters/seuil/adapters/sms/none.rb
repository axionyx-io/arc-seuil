# frozen_string_literal: true

module Seuil
  module Adapters
    module Sms
      # Aucun système relié (« none ») : défaut en production quand SEUIL_SMS_ADAPTER n'est pas réglé. Rien n'est
      # envoyé, jamais « envoyé » : la remise échoue (Error, sans reprise) et l'appelant se replie (e-mail).
      class None < Base
        def initialize(**)
          super()
        end

        def send_sms(to:, body:)
          raise Error, "passerelle SMS non reliée"
        end

        def status(message_ref) = message_ref.with(status: "unknown")

        def healthy? = false

        def unlinked? = true
      end
    end
  end
end
