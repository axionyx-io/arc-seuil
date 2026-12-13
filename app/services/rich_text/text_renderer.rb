# frozen_string_literal: true

module RichText
  # Texte brut (partie texte des e-mails, description d'un rendez-vous iCalendar) : aucune marque de mise en forme ;
  # titres seuls sur leur ligne, puces « – », listes « 1. », lien « libellé (adresse) », tableau ligne par ligne
  # (cellules séparées par « | »), paragraphes séparés par une ligne vide. Même convention que SafeMarkdown.to_text.
  class TextRenderer < Renderer
    def render
      @root["content"].map { |node| block(node) }.reject(&:empty?).join("\n\n")
    end

    private

    def block(node, depth = 0)
      case node["type"]
      when "paragraph", "heading" then inline(node)
      when "bulletList" then list(node, depth) { "–" }
      when "orderedList"
        start = node.dig("attrs", "start") || 1
        list(node, depth) { |i| "#{start + i}." }
      when "blockquote" then Array(node["content"]).map { |c| block(c, depth) }.join("\n")
      when "table"
        Array(node["content"]).map { |row| Array(row["content"]).map { |cell| cell_text(cell) }.join(" | ") }.join("\n")
      when "image" then node.dig("attrs", "alt").to_s
      when "horizontalRule", "pageBreak" then "—"
      when "smartBlock" then @smart_blocks[node.dig("attrs", "kind")].to_s
      else ""
      end
    end

    def list(node, depth)
      Array(node["content"]).each_with_index.map do |item, i|
        parts = Array(item["content"]).map { |child| block(child, depth + 1) }
        "#{'  ' * depth}#{yield(i)} #{parts.join("\n")}"
      end.join("\n")
    end

    def cell_text(cell) = Array(cell["content"]).map { |c| block(c) }.join(" ").tr("\n", " ")

    def inline(node)
      Array(node["content"]).map do |child|
        case child["type"]
        when "text"
          link = Array(child["marks"]).find { |m| m["type"] == "link" }
          link ? "#{child['text']} (#{link.dig('attrs', 'href')})" : child["text"]
        when "hardBreak" then "\n"
        when "variable" then value_of(child.dig("attrs", "key"))
        else ""
        end
      end.join
    end
  end
end
