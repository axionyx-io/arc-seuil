# frozen_string_literal: true

module RichText
  # Feuille de style du contenu riche, GÉNÉRÉE depuis le schéma (ADR-0030 §2) : chaque valeur fermée devient une classe.
  # `bin/rails seuil:rich_text:export` réécrit app/assets/stylesheets/rich_text.css et app/frontend/lib/rich_text_schema.json ;
  # spec/services/rich_text/generated_files_spec.rb échoue si l'un des deux n'est plus à jour.
  module Stylesheet
    CSS_PATH = Rails.root.join("app/assets/stylesheets/rich_text.css")
    JSON_PATH = Rails.root.join("app/frontend/lib/rich_text_schema.json")

    # Éditeur du bloc « Texte » de l'accueil (V2 point 17) : règles fixes, hors schéma, écrites ICI parce que le fichier
    # dérivé est réécrit par l'export (elles avaient été ajoutées à la main à rich_text.css, effacées au premier export).
    EDITOR_LIMITS_CSS = <<~CSS.chomp
      /* Bloc « Texte » de l'accueil : couleur illisible sur le fond de la zone (sous 3:1) désactivée,
         barrée ; compteur de caractères tapés sous l'éditeur. */
      .rt-swatch:disabled { opacity: 0.35; cursor: not-allowed; background-image: linear-gradient(to top right, transparent 46%, #111827 48%, #111827 52%, transparent 54%); }
      .rt-counter { margin: 4px 0 0; font-size: 0.875rem; color: var(--muted, #4b5563); text-align: right; }
      .rt-counter--full { color: var(--danger, #b91c1c); font-weight: 600; }
      /* Région vivante TOUJOURS rendue (revue dc-m1) : masquée (display: none) tant qu'elle est vide, son premier message
         était souvent tu par les lecteurs d'écran ; vide, elle ne prend aucune place. */
      .rt-paste-refused { margin: 4px 0 0; font-size: 0.875rem; color: var(--danger, #b91c1c); }
      .rt-paste-refused:empty { margin: 0; }
    CSS

    module_function

    def css
      lines = []
      lines << "/* GÉNÉRÉ par bin/rails seuil:rich_text:export depuis config/rich_text_schema.yml : ne pas modifier à la main (ADR-0030). */"
      lines << <<~CSS
        .rt { overflow-wrap: anywhere; line-height: 1.5; }
        .rt > :first-child { margin-top: 0; }
        .rt p, .rt ul, .rt ol, .rt blockquote, .rt figure, .rt .rt-table { margin: 0 0 0.75em 0; }
        .rt h2, .rt h3, .rt h4 { margin: 1em 0 0.5em 0; line-height: 1.25; }
        .rt .rt-h1 { font-size: 1.6em; }
        .rt .rt-h2 { font-size: 1.3em; }
        .rt .rt-h3 { font-size: 1.12em; }
        .rt ul, .rt ol { padding-left: 1.5em; }
        .rt li > p { margin: 0 0 0.25em 0; }
        .rt blockquote { padding: 0.25em 0 0.25em 1em; border-left: 4px solid #d1d5db; }
        .rt .rt-table { max-width: 100%; overflow-x: auto; }
        .rt table { border-collapse: collapse; width: 100%; }
        .rt th, .rt td { border: 1px solid #d1d5db; padding: 0.4em 0.6em; vertical-align: top; text-align: left; }
        .rt th { font-weight: 700; background: #f3f4f6; }
        .rt hr { border: 0; border-top: 1px solid #d1d5db; margin: 1em 0; }
        .rt hr.rt-page-break { border-top-style: dashed; }
        .rt figure { display: block; }
        .rt figure img { display: block; width: 100%; height: auto; }
        .rt .rt-img-center { margin-left: auto; margin-right: auto; }
        .rt .rt-img-right { margin-left: auto; }
        .rt .rt-img-missing { font-style: italic; }
        .rt a { text-decoration: underline; }
        .rt mark { color: #000; }
        .rt .rt-var { font: inherit; }
      CSS
      Schema.aligns.each { |a| lines << ".rt .rt-al-#{a} { text-align: #{a}; }" }
      Schema.indents.reject(&:zero?).each { |i| lines << ".rt .rt-in-#{i} { margin-left: #{i * 1.5}em; }" }
      Schema.widths.each { |w| lines << ".rt .rt-w-#{w} { width: #{w}%; }" }
      Schema.colors.each { |key, hex| lines << ".rt .rt-c-#{key} { color: #{hex.downcase}; }" }
      Schema.highlights.each { |key, hex| lines << ".rt .rt-hl-#{key}, .rt-swatch.rt-hl-#{key} { background-color: #{hex.downcase}; }" }
      Schema.colors.each { |key, hex| lines << ".rt-bg-c-#{key} { background-color: #{hex.downcase}; }" }
      Schema.fonts.each { |key, spec| lines << ".rt .rt-f-#{key} { font-family: #{spec.fetch('css')}; }" }
      Schema.sizes.each { |key, px| lines << ".rt .rt-s-#{key} { font-size: #{px / 16.0}em; }" }
      lines << "" << EDITOR_LIMITS_CSS
      lines.join("\n") + "\n"
    end

    def write!
      File.write(CSS_PATH, css)
      File.write(JSON_PATH, Schema.export)
    end

    def fresh?
      File.exist?(CSS_PATH) && File.read(CSS_PATH) == css && File.exist?(JSON_PATH) && File.read(JSON_PATH) == Schema.export
    end
  end
end
