# frozen_string_literal: true

require "cgi"
require "digest"

module Seuil
  # Guide d'administration en PDF (docs/administration.md → docs/administration.pdf), Ruby pur, sans Rails.
  # - Markdown → HTML : convertisseur du SOUS-ENSEMBLE écrit dans les guides (titres, paragraphes, listes à un niveau,
  #   tableaux, images seules sur leur ligne, citations, gras, code, liens, commentaires HTML ignorés). Les ancres
  #   suivent la règle de GitHub (même lien dans le dépôt et dans le PDF). Toute autre construction est refusée
  #   (Unsupported), jamais rendue de travers.
  # - Impression : Chromium (Playwright, déjà dans l'image de développement et de test), A4, polices DejaVu de
  #   vendor/fonts (NOTICE) ; empreinte SHA-256 du Markdown imprimée dans le colophon, relue par la spec (PDF à jour).
  # Lancé par bin/doc-pdf ; vérifié par spec/docs/administration_doc_spec.rb.
  class DocPdf
    class Unsupported < StandardError; end

    ROOT = File.expand_path("../..", __dir__)
    SOURCE = "docs/administration.md"
    TARGET = "docs/administration.pdf"
    CSS = File.join(__dir__, "doc_pdf.css")
    FINGERPRINT_LABEL = "Empreinte SHA-256 du texte source et de ses captures"

    IMAGE = /^!\[[^\]]*\]\(([^)\s]+)\)\s*$/

    # Empreinte du texte ET des captures qu'il cite (dans l'ordre) : une capture refaite rend le PDF périmé.
    def self.fingerprint(markdown, docs_dir: File.join(ROOT, "docs"))
      images = markdown.scan(IMAGE).flatten.map do |src|
        path = File.join(docs_dir, src)
        "#{src}:#{File.exist?(path) ? Digest::SHA256.file(path).hexdigest : 'absent'}"
      end
      Digest::SHA256.hexdigest([ markdown, *images ].join("\n"))
    end

    # Le PDF est celui du Markdown donné : son colophon (bas de la page de titre) porte l'empreinte du texte source.
    def self.pdf_current?(pdf_path, markdown, docs_dir: File.join(ROOT, "docs"))
      require "pdf-reader"
      text = PDF::Reader.new(pdf_path).pages.first.text.gsub(/\s+/, "")
      text.include?(fingerprint(markdown, docs_dir: docs_dir))
    end

    # Règle des ancres de GitHub : minuscules, ponctuation retirée (lettres accentuées, chiffres, « _ » et « - »
    # gardés), espaces → « - » ; un titre répété reçoit -1, -2…
    def self.slug(text)
      text.strip.downcase.gsub(/[^\p{L}\p{M}\p{N}_\- ]/, "").tr(" ", "-")
    end

    def initialize(markdown, title: "Guide d'administration d'Arc Seuil", docs_dir: File.join(ROOT, "docs"))
      @markdown = markdown
      @docs_dir = docs_dir
      @title = title
      @slugs = Hash.new(0)
      @toc = []
    end

    attr_reader :toc

    # Corps HTML du document (sans enveloppe) : utilisé par #html et par la spec.
    def body
      @body ||= render_blocks(@markdown.gsub(/<!--.*?-->/m, "").lines.map(&:chomp))
    end

    def html(base_href:, fonts_href:, version:)
      css = File.read(CSS).gsub("%FONTS%", fonts_href)
      <<~HTML
        <!DOCTYPE html>
        <html lang="fr"><head><meta charset="utf-8"><title>#{h(@title)}</title><base href="#{h(base_href)}">
        <style>#{css}</style></head><body>
        <section class="cover"><div class="cover__main"><p class="cover__product">Arc Seuil</p>
        <h1 class="cover__title">#{h(@title)}</h1><p class="cover__version">Version #{h(version)}</p></div>
        <div class="colophon"><p>Document généré depuis <code>#{SOURCE}</code> par <code>bin/doc-pdf</code>.</p>
        <p>#{FINGERPRINT_LABEL} : <code>#{self.class.fingerprint(@markdown, docs_dir: @docs_dir)}</code></p></div></section>
        <nav class="toc"><h2>Sommaire</h2><ol>#{toc_html}</ol></nav>
        <main>#{body}</main>
        </body></html>
      HTML
    end

    private

    # Capture de téléphone (étroite, au plus 800 px, et plus haute que large de 30 %) : bornée à 150 mm, pour qu'elle
    # suive le texte qui la précède au lieu d'occuper seule une page (page 11 presque vide, verdict de la remise v4,
    # 12/12). Une vue d'ensemble haute (1181 px de large) n'est jamais réduite ainsi : son texte imprimé tomberait sous
    # 4 pt.
    def portrait?(src)
      path = File.join(@docs_dir, src)
      return false unless src.end_with?(".png") && File.file?(path)
      width, height = File.binread(path, 8, 16).unpack("NN") # en-tête IHDR du PNG
      width <= 800 && height > width * 1.3
    end

    def toc_html
      body
      @toc.map do |level, id, text|
        %(<li class="toc__l#{level}"><a href="##{id}">#{inline(text)}</a></li>)
      end.join
    end

    def render_blocks(lines)
      out = []
      i = 0
      first_h1 = true
      while i < lines.size
        line = lines[i]
        case line
        when /\A\s*\z/
          i += 1
        when /\A(\#{1,6})\s+(.*)\z/
          level = Regexp.last_match(1).size
          text = Regexp.last_match(2)
          if level == 1 && first_h1 # le titre du document est sur la couverture
            first_h1 = false
            i += 1
            next
          end
          if text == "Sommaire" # remplacé par le sommaire généré (titres de niveaux 2 et 3)
            i += 1
            i += 1 while i < lines.size && !lines[i].match?(/\A\#{1,2}\s/)
            next
          end
          id = anchor(text)
          @toc << [ level, id, text ] if level.between?(2, 3)
          out << %(<h#{level} id="#{id}">#{inline(text)}</h#{level}>)
          i += 1
        when /\A!\[([^\]]*)\]\(([^)\s]+)\)\s*\z/
          alt = Regexp.last_match(1)
          src = Regexp.last_match(2)
          klass = portrait?(src) ? %( class="figure--portrait") : ""
          out << %(<figure#{klass}><img src="#{h(src)}" alt="#{h(alt)}"><figcaption>#{inline(alt)}</figcaption></figure>)
          i += 1
        when /\A\|/
          rows = []
          while i < lines.size && lines[i].start_with?("|")
            rows << lines[i]
            i += 1
          end
          out << table(rows)
        when /\A>\s?/
          quote = []
          while i < lines.size && lines[i].start_with?(">")
            quote << lines[i].sub(/\A>\s?/, "")
            i += 1
          end
          out << "<blockquote>#{render_blocks(quote)}</blockquote>"
        when /\A(-|\d+\.)\s+/
          ordered = !line.start_with?("-")
          items = []
          while i < lines.size && (m = lines[i].match(/\A(-|\d+\.)\s+(.*)\z/)) && (m[1] == "-") != ordered
            item = [ m[2] ]
            i += 1
            while i < lines.size && lines[i].match?(/\A {2,4}\S/)
              raise Unsupported, "liste imbriquée, ligne #{i + 1} : #{lines[i]}" if lines[i].match?(/\A {2,4}(-|\d+\.)\s/)

              item << lines[i].strip
              i += 1
            end
            items << "<li>#{inline(item.join(' '))}</li>"
          end
          tag = ordered ? "ol" : "ul"
          out << "<#{tag}>#{items.join}</#{tag}>"
        when /\A(```|    |\t|<[a-z])/
          raise Unsupported, "bloc non pris en charge, ligne #{i + 1} : #{line}"
        else
          para = []
          while i < lines.size && !lines[i].match?(/\A\s*\z|\A(\#{1,6}\s|\||>|!\[|-\s|\d+\.\s)/)
            para << lines[i].strip
            i += 1
          end
          out << "<p>#{inline(para.join(' '))}</p>"
        end
      end
      out.join("\n")
    end

    def table(rows)
      cells = rows.map { |r| r.strip.delete_prefix("|").delete_suffix("|").split("|").map(&:strip) }
      raise Unsupported, "tableau sans ligne de séparation : #{rows.first}" unless cells[1]&.all? { |c| c.match?(/\A:?-+:?\z/) }

      head = cells[0].map { |c| "<th>#{inline(c)}</th>" }.join
      body = cells[2..].map { |r| "<tr>#{r.map { |c| "<td>#{inline(c)}</td>" }.join}</tr>" }.join
      "<table><thead><tr>#{head}</tr></thead><tbody>#{body}</tbody></table>"
    end

    def anchor(text)
      base = self.class.slug(text.delete("`"))
      n = @slugs[base]
      @slugs[base] += 1
      n.zero? ? base : "#{base}-#{n}"
    end

    # Gras, code et liens ; tout le reste échappé. Un lien vers un autre fichier devient du texte suivi de son
    # chemin (le PDF voyage seul) ; un lien interne reste un lien.
    def inline(text)
      codes = []
      text = text.gsub(/`([^`]+)`/) { codes << Regexp.last_match(1); "\u0000#{codes.size - 1}\u0000" }
      out = h(text)
      out = out.gsub(/\[([^\]]+)\]\(([^)\s]+)\)/) do
        label = Regexp.last_match(1)
        target = CGI.unescapeHTML(Regexp.last_match(2))
        if target.start_with?("#")
          %(<a href="#{h(target)}">#{label}</a>)
        elsif target.start_with?("http")
          %(<a href="#{h(target)}">#{label}</a>)
        else
          %(#{label} <span class="ref">(docs/#{h(target.sub(/#.*\z/, ''))})</span>)
        end
      end
      out = out.gsub(/\*\*(.+?)\*\*/, '<strong>\1</strong>')
      # Italique, *x* ou _x_ : rendu (jamais laissé tel quel). Un souligné dans un mot (platform_fallback) ou une étoile
      # entourée d'espaces (2 * 3) n'en est pas un.
      out = out.gsub(/(?<![\w*])\*(?=\S)(.+?)(?<=\S)\*(?![\w*])/, '<em>\1</em>')
      out = out.gsub(/(?<!\w)_(?=\S)(.+?)(?<=\S)_(?!\w)/, '<em>\1</em>')
      out.gsub(/\u0000(\d+)\u0000/) { "<code>#{h(codes[Regexp.last_match(1).to_i])}</code>" }
    end

    def h(text) = CGI.escapeHTML(text.to_s)
  end
end
