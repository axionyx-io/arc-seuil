# frozen_string_literal: true

module RichText
  # HTML d'e-mail (ADR-0030 §2) : les messageries ignorent les feuilles de style et la CSP ne s'applique pas ; chaque
  # élément porte donc ses styles en ligne, tirés des MÊMES valeurs fermées que rich_text.css (couleurs, polices de repli,
  # tailles). Tableaux simples (Outlook), images en pièce jointe `cid:` (aucun lien externe, Q7).
  #
  # assets : ->(public_id, sha256) { { content_type:, data:, cid: } } ; la pièce jointe elle-même est ajoutée par le
  # mailer (RichText::MailParts).
  class EmailRenderer < Renderer
    BASE = "margin:0 0 12px 0;"
    HEADING_SIZES = { 1 => 26, 2 => 21, 3 => 18 }.freeze
    INDENT_PX = 24

    def render
      @root["content"].map { |node| block(node) }.join("\n").html_safe # rubocop:disable Rails/OutputSafety -- texte échappé à la source
    end

    private

    def block(node)
      attrs = node["attrs"] || {}
      case node["type"]
      when "paragraph" then %(<p style="#{BASE}#{align(attrs)}">#{inline(node).presence || '&nbsp;'}</p>)
      when "heading"
        level = attrs["level"]
        %(<#{heading_tag(level)} style="margin:16px 0 8px 0;font-size:#{HEADING_SIZES[level]}px;line-height:1.25;#{align(attrs)}">#{inline(node).presence || '&nbsp;'}</#{heading_tag(level)}>)
      when "bulletList" then %(<ul style="margin:0 0 12px 0;padding-left:24px;">#{items(node)}</ul>)
      when "orderedList"
        start = attrs["start"] ? %( start="#{attrs['start'].to_i}") : ""
        %(<ol#{start} style="margin:0 0 12px 0;padding-left:24px;">#{items(node)}</ol>)
      when "blockquote"
        %(<blockquote style="margin:0 0 12px 0;padding:4px 0 4px 16px;border-left:4px solid #D1D5DB;color:#374151;">#{blocks(node)}</blockquote>)
      when "table" then table(node)
      when "image" then image(attrs)
      when "horizontalRule" then %(<hr style="border:0;border-top:1px solid #D1D5DB;margin:16px 0;">)
      when "pageBreak" then ""
      when "smartBlock" then @smart_blocks[attrs["kind"]].to_s
      else ""
      end
    end

    def blocks(node) = Array(node["content"]).map { |c| block(c) }.join
    def items(node)
      Array(node["content"]).map do |item|
        para = single_paragraph(item)
        %(<li style="margin:0 0 4px 0;">#{para ? inline(para) : blocks(item)}</li>)
      end.join
    end

    def table(node)
      rows = Array(node["content"]).map do |row|
        cells = Array(row["content"]).map do |cell|
          name = cell["type"] == "tableHeader" ? "th" : "td"
          span = %w[colspan rowspan].filter_map { |a| %( #{a}="#{cell.dig('attrs', a).to_i}") if cell.dig("attrs", a) }.join
          weight = name == "th" ? "font-weight:bold;background:#F3F4F6;" : ""
          %(<#{name}#{span} style="border:1px solid #D1D5DB;padding:6px 8px;vertical-align:top;text-align:left;#{weight}">#{blocks(cell)}</#{name}>)
        end
        "<tr>#{cells.join}</tr>"
      end
      %(<table role="presentation" cellpadding="0" cellspacing="0" style="border-collapse:collapse;width:100%;margin:0 0 12px 0;">#{rows.join}</table>)
    end

    def image(attrs)
      found = asset(attrs)
      alt = ERB::Util.html_escape(attrs["alt"].to_s)
      return %(<p style="#{BASE}">#{alt}</p>) unless found && found[:cid]

      width = attrs["width"] || 100
      align = { "left" => "left", "right" => "right" }.fetch(attrs["align"], "center")
      %(<p style="#{BASE}text-align:#{align};"><img src="cid:#{ERB::Util.html_escape(found[:cid])}" alt="#{alt}" width="#{(600 * width / 100.0).round}" style="max-width:100%;height:auto;border:0;"></p>)
    end

    def align(attrs)
      out = +""
      out << "text-align:#{attrs['textAlign']};" if attrs["textAlign"]
      out << "margin-left:#{attrs['indent'] * INDENT_PX}px;" if attrs["indent"]
      out
    end

    def inline(node) = serialize_inline(node["content"])

    def leaf(node)
      case node["type"]
      when "text" then ERB::Util.html_escape(node["text"]).to_str
      when "hardBreak" then "<br>"
      when "variable" then ERB::Util.html_escape(value_of(node.dig("attrs", "key"))).to_str
      else ""
      end
    end

    def open_mark(mark)
      case mark["type"]
      when "bold" then "<strong>"
      when "italic" then "<em>"
      when "underline" then "<u>"
      when "strike" then "<s>"
      when "textStyle" then %(<span style="#{text_style(mark['attrs'])}">)
      when "highlight" then %(<span style="background-color:#{Schema.highlights.fetch(mark.dig('attrs', 'color'))};">)
      when "link" then %(<a href="#{ERB::Util.html_escape(mark.dig('attrs', 'href'))}" style="color:#1D4ED8;text-decoration:underline;">)
      else ""
      end
    end

    def close_mark(mark)
      { "bold" => "</strong>", "italic" => "</em>", "underline" => "</u>", "strike" => "</s>", "textStyle" => "</span>",
        "highlight" => "</span>", "link" => "</a>" }.fetch(mark["type"], "")
    end

    def text_style(attrs)
      out = +""
      out << "color:#{Schema.colors.fetch(attrs['color'])};" if attrs["color"]
      out << "font-family:#{Schema.fonts.fetch(attrs['font']).fetch('email')};" if attrs["font"]
      out << "font-size:#{Schema.sizes.fetch(attrs['size'])}px;" if attrs["size"]
      ERB::Util.html_escape(out).to_str.gsub("&#39;", "'")
    end
  end
end
