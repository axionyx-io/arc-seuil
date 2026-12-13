# frozen_string_literal: true

module Seuil
  module Adapters
    module Printing
      # Serveur d'impression en mémoire : journal des travaux et de leur contenu (tests).
      class Fake < Base
        attr_reader :jobs

        def initialize(**)
          super()
          @jobs = {}
        end

        def printers(site)
          [ Printer.new(name: "Étiqueteuse accueil", site: site, kind: "label"), Printer.new(name: "Étiqueteuse secours", site: site, kind: "label") ]
        end

        def print_label(pdf_io, printer:)
          raise Error, "PDF vide" if pdf_io.nil?

          content = pdf_io.respond_to?(:read) ? pdf_io.read : pdf_io.to_s
          raise Error, "PDF vide" if content.empty?

          id = "J-#{SecureRandom.hex(4)}"
          @jobs[id] = { printer: printer.name, bytes: content.bytesize }
          JobRef.new(id: id, printer: printer.name, status: "printed")
        end

        def status(job_ref)
          @jobs.key?(job_ref.id) ? job_ref : job_ref.with(status: "unknown")
        end

        def healthy?
          true
        end
      end
    end
  end
end
