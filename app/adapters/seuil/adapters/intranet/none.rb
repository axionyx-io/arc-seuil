# frozen_string_literal: true

module Seuil
  module Adapters
    module Intranet
      # Aucun intranet relié (« none ») : défaut en production quand SEUIL_INTRANET_ADAPTER n'est pas réglé. Rien n'est
      # publié ni présenté comme publié : IntranetAnnouncements ne synchronise pas. Affiché « non relié ».
      class None < Base
        def initialize(**)
          super()
        end

        def publish(_announcement)
          raise Error, "intranet non relié"
        end

        def unpublish(_publication_ref)
          raise Error, "intranet non relié"
        end

        def feed = []

        def healthy? = false

        def unlinked? = true
      end
    end
  end
end
