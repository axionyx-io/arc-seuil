# frozen_string_literal: true

module Seuil
  module Adapters
    module Printing
      # Impression par le navigateur (AirPrint) : l'adaptateur ne fait rien côté serveur, le PDF est
      # rendu et le poste d'accueil ou l'iPad l'imprime. Choix par défaut en Community (Q3).
      class Browser < Base
        def printers(site)
          [ Printer.new(name: site.respond_to?(:name) ? "Navigateur — #{site.name}" : "Navigateur", site: site, kind: "browser") ]
        end

        def print_label(pdf_io, printer:)
          raise Error, "PDF vide" if pdf_io.nil? || (pdf_io.respond_to?(:size) && pdf_io.size.to_i.zero?)

          JobRef.new(id: "browser-#{SecureRandom.hex(4)}", printer: printer.name, status: "handed_to_browser")
        end

        def status(job_ref)
          job_ref
        end

        def healthy?
          true
        end
      end
    end
  end
end
