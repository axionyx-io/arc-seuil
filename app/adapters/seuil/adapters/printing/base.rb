# frozen_string_literal: true

module Seuil
  module Adapters
    module Printing
      # Impression d'étiquettes visiteur (INT-06, REC-07) : PDF au format de l'étiquette, imprimé par le
      # navigateur (AirPrint) par défaut, ou envoyé à un serveur d'impression du site.
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end

        # Imprimantes disponibles pour un site.
        def printers(site)
          raise NotImplementedError
        end

        # Envoie un PDF à l'imprimante ; retourne un JobRef.
        def print_label(pdf_io, printer:)
          raise NotImplementedError
        end

        def status(job_ref)
          raise NotImplementedError
        end

        def healthy?
          raise NotImplementedError
        end
      end
    end
  end
end
