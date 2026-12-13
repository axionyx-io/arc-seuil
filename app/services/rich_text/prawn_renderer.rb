# frozen_string_literal: true

require "prawn"
require "prawn/table"

module RichText
  # Rendu PDF (Prawn) d'un SeuilDoc (ADR-0030 §2), pour PolicyPdf et tout PDF de texte : titres, paragraphes alignés,
  # listes imbriquées, citations, tableaux (prawn-table), images, saut de page ; marques par `formatted_text`.
  # Polices : PdfFonts (DejaVu, Unicode, droite à gauche) ; la famille choisie à l'écran n'a pas d'équivalent embarqué,
  # la taille, la graisse, la couleur et le soulignement sont rendus à l'identique.
  class PrawnRenderer < Renderer
    BASE_SIZE = 10
    HEADING_SIZES = { 1 => 18, 2 => 15, 3 => 12.5 }.freeze
    INDENT = 14

    # Écrit le document dans `pdf` (Prawn::Document déjà préparé par l'appelant, polices comprises).
    def draw(pdf, printable: nil)
      @pdf = pdf
      @printable = printable || ->(text) { text }
      nodes = @root["content"] # arbre unique du point 15 (texte, HTML, e-mail, PDF)
      nodes.each_with_index { |node, i| block(node, 0, following: nodes[(i + 1)..]) } # titres gardés avec la suite (point 16)
      pdf
    end

    def render
      pdf = Prawn::Document.new(page_size: "A4", margin: 50)
      printable = PdfFonts.apply!(pdf)
      pdf.font_size(BASE_SIZE)
      draw(pdf, printable: printable)
      pdf.render
    end

    private

    def block(node, indent, following: nil)
      attrs = node["attrs"] || {}
      case node["type"]
      when "paragraph" then paragraph(node, attrs, indent, BASE_SIZE)
      when "heading"
        keep_with_next(node, following) if following.present?
        @pdf.move_down 4
        paragraph(node, attrs, indent, HEADING_SIZES[attrs["level"]], bold: true)
      when "bulletList", "orderedList" then list(node, indent)
      when "blockquote"
        @pdf.indent(INDENT) { Array(node["content"]).each { |c| block(c, indent) } }
      when "table" then table(node, indent)
      when "image" then image(attrs)
      when "horizontalRule"
        @pdf.stroke_color "D1D5DB"
        @pdf.stroke_horizontal_rule
        @pdf.stroke_color "000000"
        @pdf.move_down 8
      when "pageBreak" then @pdf.start_new_page
      when "smartBlock"
        text = @smart_blocks[attrs["kind"]]
        @pdf.text(@printable.call(text.to_s)) if text.present?
      end
    end

    def paragraph(node, attrs, indent, size, bold: false)
      fragments = fragments(node, size, bold)
      fragments = [ { text: " ", size: size } ] if fragments.empty?
      left = (indent + (attrs["indent"] || 0)) * INDENT
      align = (attrs["textAlign"] || "left").to_sym
      @pdf.indent(left) { @pdf.formatted_text(fragments, align: align, leading: 2) }
      @pdf.move_down 6
    end

    # Un titre n'est jamais le dernier élément d'une page (geste du 08/12, point 16) : s'il ne reste pas la place du titre,
    # des titres qui le suivent directement (sous-titre ; revue te-m1) et de deux lignes du texte, il passe à la page
    # suivante avec eux. `following` : les nœuds qui suivent, au premier niveau du document.
    def keep_with_next(node, following)
      headings = [ node ] + following.take_while { |n| n["type"] == "heading" }
      return if headings.size > following.size # rien que des titres après : pas de texte à garder

      lines = 2 * (@pdf.font.height_at(BASE_SIZE) + 2)
      needed = headings.sum { |h| 4 + heading_height(h) + 6 } + lines
      # Revue te-m2 : une suite de titres plus haute qu'une page ne peut pas tenir ensemble ; on garde alors seulement ce titre
      # et deux lignes (jamais une cascade de pages presque vides, une par titre).
      needed = 4 + heading_height(node) + 6 + lines if needed > @pdf.bounds.height
      @pdf.start_new_page if @pdf.cursor < needed
    end

    def heading_height(node)
      size = HEADING_SIZES[node.dig("attrs", "level")]
      @pdf.height_of_formatted(fragments(node, size, true).presence || [ { text: " ", size: size } ], leading: 2)
    end

    def list(node, indent)
      start = node.dig("attrs", "start") || 1
      Array(node["content"]).each_with_index do |item, i|
        marker = node["type"] == "bulletList" ? "•" : "#{start + i}."
        @pdf.indent((indent * INDENT) + 2) do
          @pdf.float { @pdf.text(marker, size: BASE_SIZE) }
          @pdf.indent(INDENT) { Array(item["content"]).each { |child| block(child, 0) } }
        end
      end
    end

    def table(node, indent)
      rows = Array(node["content"]).map do |row|
        Array(row["content"]).map do |cell|
          spans = { colspan: cell.dig("attrs", "colspan") || 1, rowspan: cell.dig("attrs", "rowspan") || 1 }
          header = cell["type"] == "tableHeader"
          text = Array(cell["content"]).map { |p| inline_markup(p) }.join("\n")
          { content: text, inline_format: true, font_style: header ? :bold : :normal,
            background_color: header ? "F3F4F6" : nil, **spans }.compact
        end
      end
      @pdf.indent(indent * INDENT) do
        @pdf.table(rows, width: @pdf.bounds.width, cell_style: { size: BASE_SIZE - 1, border_color: "D1D5DB", padding: 4 })
      end
      @pdf.move_down 8
    rescue Prawn::Errors::CannotFit, Prawn::Errors::InvalidTableSpan
      Array(node["content"]).each do |row|
        @pdf.text(@printable.call(Array(row["content"]).map { |c| TextRenderer.new(Document.parse({ "type" => "doc", "content" => c["content"] }, profile: :long), values: @values).render.tr("\n", " ") }.join(" | ")))
      end
    end

    def image(attrs)
      found = asset(attrs)
      if found.nil? || !found[:content_type].to_s.match?(%r{\Aimage/(png|jpeg)\z})
        @pdf.text(@printable.call(attrs["alt"].to_s), color: "555555") if attrs["alt"].present?
        return
      end

      width = @pdf.bounds.width * (attrs["width"] || 100) / 100.0
      position = (attrs["align"] || "center").to_sym
      @pdf.image(StringIO.new(found[:data]), fit: [ width, 500 ], position: position)
      @pdf.move_down 8
    end

    def fragments(node, size, bold)
      Array(node["content"]).flat_map do |child|
        case child["type"]
        when "text" then [ fragment(child["text"], child["marks"], size, bold) ]
        when "hardBreak" then [ { text: "\n", size: size } ]
        when "variable" then [ fragment(value_of(child.dig("attrs", "key")), nil, size, bold) ]
        else []
        end
      end.reject { |f| f[:text].empty? }
    end

    def fragment(text, marks, size, bold)
      out = { text: @printable.call(text), size: size, styles: bold ? [ :bold ] : [] }
      Array(marks).each do |mark|
        case mark["type"]
        when "bold" then out[:styles] |= [ :bold ]
        when "italic" then out[:styles] |= [ :italic ]
        when "underline" then out[:styles] |= [ :underline ]
        when "strike" then out[:styles] |= [ :strikethrough ]
        when "textStyle"
          a = mark["attrs"]
          out[:color] = Schema.colors.fetch(a["color"]).delete("#") if a["color"]
          out[:size] = (Schema.sizes.fetch(a["size"]) * 0.75 * BASE_SIZE / 12.0).round(1) if a["size"]
        when "highlight" then out[:styles] |= [] # Prawn : pas de fond de texte simple ; la couleur reste à l'écran
        when "link"
          out[:link] = mark.dig("attrs", "href")
          out[:color] ||= "1D4ED8"
          out[:styles] |= [ :underline ]
        end
      end
      out
    end

    # Cellule de tableau : balises inline de Prawn (<b>, <i>, <u>, <color>, <link>), texte échappé.
    def inline_markup(paragraph)
      Array(paragraph["content"]).map do |child|
        text = case child["type"]
        when "text" then child["text"]
        when "variable" then value_of(child.dig("attrs", "key"))
        when "hardBreak" then "\n"
        else ""
        end
        escaped = @printable.call(text).gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
        Array(child["marks"]).reverse_each do |mark|
          escaped = case mark["type"]
          when "bold" then "<b>#{escaped}</b>"
          when "italic" then "<i>#{escaped}</i>"
          when "underline" then "<u>#{escaped}</u>"
          when "strike" then "<strikethrough>#{escaped}</strikethrough>"
          when "textStyle"
                      color = mark.dig("attrs", "color")
                      color ? %(<color rgb="#{Schema.colors.fetch(color).delete('#')}">#{escaped}</color>) : escaped
          when "link" then %(<link href="#{mark.dig('attrs', 'href').gsub('"', '%22')}">#{escaped}</link>)
          else escaped
          end
        end
        escaped
      end.join
    end
  end
end
