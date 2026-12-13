# frozen_string_literal: true

module RichText
  # Markdown restreint (SafeMarkdown) ou texte brut → SeuilDoc, sans perte (CDC V2 §15 P6) : MÊME découpage en blocs
  # que SafeMarkdown.blocks, mêmes règles d'emphase et de liens. Sert la migration des textes existants et l'affichage
  # des versions de règlement signées restées en Markdown (jamais réécrites, ADR-0030 §5).
  # Les variables {{ clé }} d'un gabarit d'e-mail deviennent des pastilles.
  module MarkdownImporter
    VARIABLE = EmailTemplate::PLACEHOLDER

    module_function

    # `variables: false` : « {{…}} » reste du texte (règlement d'avant la V2, où rien n'était insérable). Sinon, seule
    # une donnée du contexte devient une pastille ; une autre clé reste du texte (jamais un document refusé à la lecture).
    def from_markdown(markdown, profile: :long, context: nil, variables: true)
      with_variables(variables ? (context && Schema.context_variables(context)) || Schema.variables.keys : []) do
        content = SafeMarkdown.blocks(markdown).map { |block| block_node(block) }
        Document.parse({ "type" => "doc", "content" => content }, profile: profile, context: context)
      end
    end

    def with_variables(keys)
      previous = Thread.current[:seuil_markdown_variables]
      Thread.current[:seuil_markdown_variables] = keys
      yield
    ensure
      Thread.current[:seuil_markdown_variables] = previous
    end

    # Texte brut (confidentialité, consignes, textes du site) : un paragraphe par bloc séparé d'une ligne vide, les
    # retours à la ligne gardés (ils s'affichaient en `white-space: pre-line`). Aucun signe n'est interprété.
    def from_plain(text, profile: :long, context: nil)
      with_variables((context && Schema.context_variables(context)) || Schema.variables.keys) { plain_document(text, profile, context) }
    end

    def plain_document(text, profile, context)
      paragraphs = text.to_s.gsub("\r\n", "\n").split(/\n{2,}/).map(&:strip).reject(&:empty?)
      content = paragraphs.map do |para|
        lines = para.split("\n")
        inline = lines.each_with_index.flat_map do |line, i|
          nodes = variables(line, [])
          i < lines.size - 1 ? nodes + [ { "type" => "hardBreak" } ] : nodes
        end
        { "type" => "paragraph", "content" => inline }
      end
      Document.parse({ "type" => "doc", "content" => content }, profile: profile, context: context)
    end

    def block_node(block)
      case block.type
      when :heading then { "type" => "heading", "attrs" => { "level" => block.level }, "content" => inline(block.text) }
      when :paragraph
        lines = block.text.split("\n")
        content = lines.each_with_index.flat_map { |l, i| i < lines.size - 1 ? inline(l) + [ { "type" => "hardBreak" } ] : inline(l) }
        { "type" => "paragraph", "content" => content }
      else
        items = block.items.map { |item| { "type" => "listItem", "content" => [ { "type" => "paragraph", "content" => inline(item) } ] } }
        { "type" => block.type == :bullets ? "bulletList" : "orderedList", "content" => items }
      end
    end

    # Même grammaire que SafeMarkdown.inline_html : liens mis de côté, puis gras (**…**), puis italique (*…* ou _…_).
    def inline(text)
      text = text.to_s.delete("\u0000")
      nodes = []
      position = 0
      text.to_enum(:scan, SafeMarkdown::LINK).each do
        match = Regexp.last_match
        label, url = match[1], match[2]
        next if url.match?(/["']/) # SafeMarkdown : une URL à apostrophe ou guillemet reste du texte

        nodes.concat(emphasis(text[position...match.begin(0)], []))
        nodes.concat(emphasis(label, [ { "type" => "link", "attrs" => { "href" => url } } ]))
        position = match.end(0)
      end
      nodes.concat(emphasis(text[position..], []))
      nodes
    end

    def emphasis(text, marks)
      return [] if text.nil? || text.empty?

      out = []
      text.split(/(\*\*[^*\n]{1,500}\*\*)/).each do |part|
        if (bold = part.match(/\A\*\*([^*\n]{1,500})\*\*\z/))
          out.concat(italic(bold[1], marks + [ { "type" => "bold" } ]))
        else
          out.concat(italic(part, marks))
        end
      end
      out
    end

    def italic(text, marks)
      out = []
      position = 0
      text.to_enum(:scan, /(?<![*\w])[*_]([^*_\n]{1,500})[*_](?![*\w])/).each do
        match = Regexp.last_match
        out.concat(variables(text[position...match.begin(0)], marks))
        out.concat(variables(match[1], marks + [ { "type" => "italic" } ]))
        position = match.end(0)
      end
      out.concat(variables(text[position..], marks))
    end

    def variables(text, marks)
      return [] if text.nil? || text.empty?

      out = []
      position = 0
      text.to_enum(:scan, VARIABLE).each do
        match = Regexp.last_match
        out << text_node(text[position...match.begin(0)], marks)
        allowed = Thread.current[:seuil_markdown_variables] || Schema.variables.keys
        out << (allowed.include?(match[1]) ? { "type" => "variable", "attrs" => { "key" => match[1] } } : text_node(match[0], marks))
        position = match.end(0)
      end
      out << text_node(text[position..], marks)
      out.compact
    end

    def text_node(text, marks)
      return nil if text.nil? || text.empty?

      node = { "type" => "text", "text" => text }
      node["marks"] = marks if marks.any?
      node
    end
  end
end
