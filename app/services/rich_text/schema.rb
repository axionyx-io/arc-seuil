# frozen_string_literal: true

module RichText
  # Schéma SeuilDoc (ADR-0030), lu une fois depuis config/rich_text_schema.yml : la seule définition des nœuds, marques,
  # couleurs, polices, tailles, blocs intelligents et variables du contenu riche.
  module Schema
    PATH = Rails.root.join("config/rich_text_schema.yml")
    SHA256 = /\A[0-9a-f]{64}\z/

    module_function

    def data
      @data ||= RichText.deep_freeze(YAML.safe_load_file(PATH, permitted_classes: [], aliases: false))
    end

    def reload!
      @data = nil
      @blank_pattern = nil
      data
    end

    def version = data.fetch("version")
    def limits = data.fetch("limits")
    def profile(name) = data.fetch("profiles").fetch(name.to_s) { raise ArgumentError, "profil inconnu : #{name}" }
    def profiles = data.fetch("profiles").keys
    def node(type) = data.fetch("nodes")[type]
    def colors = data.fetch("colors")
    def highlights = data.fetch("highlights")
    def fonts = data.fetch("fonts")
    def sizes = data.fetch("sizes")
    def aligns = data.fetch("align")
    def indents = data.fetch("indent")
    def widths = data.fetch("width")
    def smart_blocks = data.fetch("smart_blocks")
    def variables = data.fetch("variables")

    # Variables permises dans un contexte (« policy », « email », « site_text.welcome »…) ; nil = contexte inconnu.
    def context_variables(context)
      data.fetch("contexts")[context.to_s]
    end

    # Blocs intelligents obligatoires d'un gabarit d'e-mail (« visitor_mailer.invitation »).
    def required_smart_blocks(template)
      smart_blocks.select { |_, spec| spec.fetch("templates").include?(template.to_s) }.keys
    end

    # Blancs Unicode et caractères invisibles retirés avant de juger un texte vide (clé blank du schéma).
    def blank_pattern
      @blank_pattern ||= begin
        invisible = data.fetch("blank").fetch("invisible").map { |hex| [ hex.to_i(16) ].pack("U") }.join
        Regexp.new("[\\p{Space}#{Regexp.escape(invisible)}]")
      end
    end

    # Le schéma exporté pour l'éditeur (app/frontend/lib/rich_text_schema.json) : tout sauf les exemples internes.
    def export
      JSON.pretty_generate(data) + "\n"
    end
  end
end
