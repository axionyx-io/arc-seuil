# frozen_string_literal: true

module Seuil
  module Adapters
    module Teams
      # Aucun système relié (« none ») : défaut en production quand SEUIL_TEAMS_ADAPTER n'est pas réglé. Rien n'est
      # envoyé, jamais « envoyé » : la remise échoue (Error, sans reprise) et l'appelant se replie (e-mail).
      class None < Base
        def initialize(**)
          super()
        end

        def post(recipient:, text:)
          raise Error, "Teams non relié"
        end

        def healthy? = false

        def unlinked? = true
      end
    end
  end
end
