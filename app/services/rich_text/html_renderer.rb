# frozen_string_literal: true

module RichText
  # HTML pour les pages (kiosque, page visiteur, back-office, vues serveur) : AUCUN attribut style, seulement des classes
  # définies dans app/assets/stylesheets/rich_text.css (CSP `style-src 'self'`, ADR-0030 §2). Le texte est échappé à la
  # source ; le résultat repasse par une liste blanche (défense en profondeur, comme SafeMarkdown).
  class HtmlRenderer < Renderer
    TAGS = %w[div p h2 h3 h4 ul ol li blockquote table tbody tr th td figure img hr br strong em u s span mark a].freeze
    ATTRIBUTES = %w[class href rel start colspan rowspan src alt].freeze
    KIOSK_TAGS = (TAGS - %w[a]).freeze

    # kiosk: true (décision d'Axionyx du 08/12 04h34 : la tablette ne quitte JAMAIS l'application) : chaque lien devient
    # du texte normal (aucun <a>, aucun soulignement de lien) ; son adresse est ajoutée entre parenthèses quand le texte ne
    # la montre pas déjà (« notre site (acme.example) »). Seule fonction pour TOUT HTML riche servi au kiosque
    # (RichText::Translations.kiosk_html) ; l'éditeur, les e-mails et la page publique gardent le lien.
    def initialize(document, kiosk: false, **options)
      super(document, **options)
      @kiosk = kiosk
      @root = self.class.unlink(@root) if kiosk
    end

    # Arbre sans marque « link » : chaque suite de nœuds voisins qui portent le même lien est suivie, si son texte ne
    # contient pas l'adresse, d'un texte « (adresse) ».
    def self.unlink(node)
      return node unless node.is_a?(Hash) && node["content"].is_a?(Array)

      children = node["content"].map { |child| unlink(child) }
      out = []
      children.each_with_index do |child, i|
        href = link_href(child)
        out << (href ? child.merge("marks" => Array(child["marks"]).reject { |m| m["type"] == "link" }) : child)
        next if href.nil? || link_href(children[i + 1]) == href

        start = i
        start -= 1 while start.positive? && link_href(children[start - 1]) == href
        label = children[start..i].sum("") { |c| c["text"].to_s }
        shown = shown_address(href)
        out << { "type" => "text", "text" => " (#{shown})" } unless shown.empty? || label.downcase.include?(shown.downcase)
      end
      node.merge("content" => out)
    end

    def self.link_href(node)
      node.is_a?(Hash) && Array(node["marks"]).find { |m| m["type"] == "link" }&.dig("attrs", "href")
    end

    # Adresse telle qu'un visiteur la lit : sans « https:// », « mailto: », « tel: » ni barre finale.
    def self.shown_address(href) = href.to_s.sub(%r{\A(?:https?://|mailto:|tel:)}i, "").delete_suffix("/")

    def render
      html = @root["content"].map { |node| block(node) }.join("\n")
      sanitized = Rails::HTML5::SafeListSanitizer.new.sanitize(html, tags: @kiosk ? KIOSK_TAGS : TAGS, attributes: ATTRIBUTES)
      %(<div class="rt">#{sanitized}</div>).html_safe # rubocop:disable Rails/OutputSafety -- échappé puis liste blanche
    end

    private

    def block(node)
      attrs = node["attrs"] || {}
      case node["type"]
      when "paragraph" then tag("p", inline(node), classes(attrs), empty: "<br>")
      when "heading" then tag(heading_tag(attrs["level"]), inline(node), [ "rt-h#{attrs['level']}", *classes(attrs) ], empty: "<br>")
      when "bulletList" then "<ul>#{items(node)}</ul>"
      when "orderedList"
        start = attrs["start"] ? %( start="#{attrs['start'].to_i}") : ""
        "<ol#{start}>#{items(node)}</ol>"
      when "blockquote" then "<blockquote>#{blocks(node)}</blockquote>"
      when "table" then %(<div class="rt-table"><table><tbody>#{Array(node['content']).map { |row| table_row(row) }.join}</tbody></table></div>)
      when "image" then image(attrs)
      when "horizontalRule" then "<hr>"
      when "pageBreak" then %(<hr class="rt-page-break">)
      when "smartBlock" then @smart_blocks[attrs["kind"]].to_s
      else ""
      end
    end

    def blocks(node) = Array(node["content"]).map { |child| block(child) }.join

    def items(node)
      Array(node["content"]).map { |item| (para = single_paragraph(item)) ? "<li>#{inline(para)}</li>" : "<li>#{blocks(item)}</li>" }.join
    end

    def table_row(row)
      cells = Array(row["content"]).map do |cell|
        name = cell["type"] == "tableHeader" ? "th" : "td"
        span = %w[colspan rowspan].filter_map { |a| %( #{a}="#{cell.dig('attrs', a).to_i}") if cell.dig("attrs", a) }.join
        "<#{name}#{span}>#{blocks(cell)}</#{name}>"
      end
      "<tr>#{cells.join}</tr>"
    end

    def image(attrs)
      found = asset(attrs)
      alt = ERB::Util.html_escape(attrs["alt"].to_s)
      css = [ "rt-img", "rt-w-#{attrs['width'] || 100}", "rt-img-#{attrs['align'] || 'center'}" ].join(" ")
      return %(<figure class="#{css} rt-img-missing">#{alt}</figure>) unless found

      src = "data:#{found[:content_type]};base64,#{Base64.strict_encode64(found[:data])}"
      %(<figure class="#{css}"><img src="#{src}" alt="#{alt}"></figure>)
    end

    def classes(attrs)
      list = []
      list << "rt-al-#{attrs['textAlign']}" if attrs["textAlign"]
      list << "rt-in-#{attrs['indent']}" if attrs["indent"]
      list
    end

    def tag(name, content, css, empty:)
      klass = css.any? ? %( class="#{css.join(' ')}") : ""
      "<#{name}#{klass}>#{content.presence || empty}</#{name}>"
    end

    def inline(node) = serialize_inline(node["content"])

    def leaf(node)
      case node["type"]
      when "text" then ERB::Util.html_escape(node["text"]).to_str
      when "hardBreak" then "<br>"
      when "variable" then %(<span class="rt-var">#{ERB::Util.html_escape(value_of(node.dig('attrs', 'key')))}</span>)
      else ""
      end
    end

    def open_mark(mark)
      case mark["type"]
      when "bold" then "<strong>"
      when "italic" then "<em>"
      when "underline" then "<u>"
      when "strike" then "<s>"
      when "textStyle"
        a = mark["attrs"]
        css = [ a["color"] && "rt-c-#{a['color']}", a["font"] && "rt-f-#{a['font']}", a["size"] && "rt-s-#{a['size']}" ].compact
        %(<span class="#{css.join(' ')}">)
      when "highlight" then %(<mark class="rt-hl-#{mark.dig('attrs', 'color')}">)
      when "link" then %(<a href="#{ERB::Util.html_escape(mark.dig('attrs', 'href'))}" rel="noopener noreferrer">)
      else ""
      end
    end

    def close_mark(mark)
      { "bold" => "</strong>", "italic" => "</em>", "underline" => "</u>", "strike" => "</s>", "textStyle" => "</span>",
        "highlight" => "</mark>", "link" => "</a>" }.fetch(mark["type"], "")
    end
  end
end
