# frozen_string_literal: true

# Rendu d'un règlement rédigé en Markdown restreint (ADM-07, KIO-05, VIS-05 ; plan du lot 1 §4.5) : titres,
# paragraphes, listes, gras, italique, liens http(s)/mailto. Tout le texte est d'abord échappé : aucune balise
# saisie n'atteint la page ; le HTML produit repasse ensuite par une liste blanche (défense en profondeur).
# `blocks` sert le PDF (Prawn) avec la même grammaire.
module SafeMarkdown
  TAGS = %w[h2 h3 h4 p ul ol li strong em a br].freeze
  ATTRIBUTES = %w[href rel].freeze
  LINK = %r{\[([^\]\n]{1,200})\]\(((?:https?://|mailto:)[^\s)<>"']{1,500})\)}
  MAX_LENGTH = 20_000

  Block = Data.define(:type, :level, :text, :items)

  module_function

  def to_html(markdown)
    html = blocks(markdown).map { |block| block_html(block) }.join("\n")
    Rails::HTML5::SafeListSanitizer.new.sanitize(html, tags: TAGS, attributes: ATTRIBUTES)
  end

  # Découpe en blocs : titres (#, ##, ###), listes (-, *, 1.), paragraphes séparés par une ligne vide.
  def blocks(markdown)
    lines = markdown.to_s.first(MAX_LENGTH).gsub("\r\n", "\n").split("\n")
    result = []
    paragraph = []
    list = nil
    flush = lambda do
      result << Block.new(type: :paragraph, level: nil, text: paragraph.join("\n"), items: nil) if paragraph.any?
      paragraph = []
      result << list if list
      list = nil
    end
    lines.each do |line|
      if (heading = line.match(/\A(\#{1,3})\s+(.+)\z/))
        flush.call
        result << Block.new(type: :heading, level: heading[1].size, text: heading[2].strip, items: nil)
      elsif (item = line.match(/\A\s*(?:([-*])|(\d{1,3})\.)\s+(.+)\z/))
        kind = item[1] ? :bullets : :numbers
        unless list&.type == kind
          flush.call
          list = Block.new(type: kind, level: nil, text: nil, items: [])
        end
        list.items << item[3].strip
      elsif line.strip.empty?
        flush.call
      else
        result << list if list
        list = nil
        paragraph << line.strip
      end
    end
    flush.call
    result
  end

  def block_html(block)
    case block.type
    when :heading then "<h#{block.level + 1}>#{inline_html(block.text)}</h#{block.level + 1}>"
    when :paragraph then "<p>#{block.text.split("\n").map { |l| inline_html(l) }.join('<br>')}</p>"
    else
      tag = block.type == :bullets ? "ul" : "ol"
      "<#{tag}>#{block.items.map { |i| "<li>#{inline_html(i)}</li>" }.join}</#{tag}>"
    end
  end

  # Gras, italique et liens sur un texte déjà échappé. Les URL sont mises de côté (marqueurs) pendant
  # l'emphase : un « _ » ou un « * » dans une adresse ne la corrompt pas (relecture b04).
  def inline_html(text)
    escaped = ERB::Util.html_escape(text).to_str.delete("\u0000")
    urls = []
    escaped = escaped.gsub(LINK) do |match|
      label, url = Regexp.last_match(1), Regexp.last_match(2)
      # Une URL portant une apostrophe ou un guillemet reste du texte : pas de lien.
      next match if url.match?(/&quot;|&#39;/)

      urls << url
      %(<a href="\u0000#{urls.size - 1}\u0000" rel="noopener noreferrer">#{label}</a>)
    end
    escaped = escaped.gsub(/\*\*([^*\n]{1,500})\*\*/, '<strong>\1</strong>').gsub(/(?<![*\w])[*_]([^*_\n]{1,500})[*_](?![*\w])/, '<em>\1</em>')
    escaped.gsub(/\u0000(\d+)\u0000/) { urls.fetch(Regexp.last_match(1).to_i) }
  end

  # Texte brut pour la partie TEXTE d'un e-mail : même grammaire, sans aucun signe de
  # mise en forme : gras et italique retirés, puces « – », listes numérotées « 1. », lien « libellé (adresse) », titres
  # seuls sur leur ligne ; paragraphes séparés par une ligne vide.
  def to_text(markdown)
    blocks(markdown).map do |block|
      case block.type
      when :heading, :paragraph then block.text.split("\n").map { |line| inline_text(line) }.join("\n")
      when :bullets then block.items.map { |item| "– #{inline_text(item)}" }.join("\n")
      else block.items.each_with_index.map { |item, i| "#{i + 1}. #{inline_text(item)}" }.join("\n")
      end
    end.join("\n\n")
  end

  def inline_text(text)
    urls = []
    plain = text.to_s.delete("\u0000").gsub(LINK) do
      urls << "#{Regexp.last_match(1)} (#{Regexp.last_match(2)})"
      "\u0000#{urls.size - 1}\u0000"
    end
    plain = plain.gsub(/\*\*([^*\n]{1,500})\*\*/, '\1').gsub(/(?<![*\w])[*_]([^*_\n]{1,500})[*_](?![*\w])/, '\1')
    plain.gsub(/\u0000(\d+)\u0000/) { urls.fetch(Regexp.last_match(1).to_i) }
  end

  # Même mise en forme pour Prawn (inline_format : <b>, <i>, <link>), texte échappé.
  def inline_prawn(text)
    inline_html(text).gsub(%r{<strong>(.*?)</strong>}, '<b>\1</b>').gsub(%r{<em>(.*?)</em>}, '<i>\1</i>')
                     .gsub(%r{<a href="([^"]+)" rel="[^"]*">(.*?)</a>}, '<link href="\1">\2</link>')
                     .gsub("&#39;", "'").gsub("&quot;", '"') # Prawn ne connaît que &lt; &gt; &amp;
  end
end
