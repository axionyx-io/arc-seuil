# frozen_string_literal: true

module Seuil
  module Adapters
    module Intranet
      # Publication des visites d'entreprise annoncées dans l'intranet (INT-05, VIS-12) : flux JSON ou
      # appel de webhook signé. La technologie cible (Q4) est à confirmer ; le cœur ne publie que ce contrat.
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end

        # Publie une annonce ; retourne une PublicationRef.
        def publish(announcement)
          raise NotImplementedError
        end

        # Retire une annonce publiée.
        def unpublish(publication_ref)
          raise NotImplementedError
        end

        # Annonces publiées par cet adaptateur (JSON-sérialisable) ; le flux public est /api/v1/announcements (base).
        def feed
          raise NotImplementedError
        end

        def healthy?
          raise NotImplementedError
        end
      end
    end
  end
end
