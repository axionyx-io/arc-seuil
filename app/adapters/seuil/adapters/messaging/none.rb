# frozen_string_literal: true

module Seuil
  module Adapters
    module Messaging
      # Messagerie non reliée (« none ») : choix « Passer » de l'assistant d'installation (écran 5,
      # docs/installation-assistant.md), réglable plus tard (SEUIL_MESSAGING_ADAPTER=smtp ou microsoft365). Rien n'est
      # envoyé, jamais « envoyé » : chaque remise est refusée sans relance (Rejected), la notification reste en échec et
      # visible comme telle.
      class None < Base
        def initialize(**)
          super()
        end

        def deliver(_mail)
          raise Rejected, "messagerie non reliée"
        end

        def status(message_ref) = message_ref.with(status: "unknown")

        def healthy? = false

        def unlinked? = true
      end
    end
  end
end
