# frozen_string_literal: true

module RichText
  # Un document SeuilDoc validé (ADR-0030). `Document.parse` est la SEULE porte d'entrée : tout ce qui sort du schéma
  # (nœud, marque ou attribut inconnu, URL non permise, valeur hors des listes fermées, variable absente du contexte,
  # document trop grand ou trop profond) est refusé avec la liste des écarts ; rien n'est « corrigé » en silence, sauf
  # ce qui ne change pas le rendu (attributs nuls, textes vides, textes voisins de mêmes marques fusionnés).
  # Le résultat est CANONIQUE : clés et marques dans un ordre fixe, d'où une empreinte stable (Policy, ADR-0030 §5).
  class Document
    # `info` : de quoi nommer le refus à l'écran (V2 point 15, geste du 08/12 08h40) : longueur et limite (« too_long »),
    # puis la langue (Translations.assign) et le champ (SiteSettings#rich_text_changes) ajoutés en remontant.
    Invalid = Class.new(StandardError) do
      attr_reader :errors, :info

      def initialize(errors, info: {})
        @errors = Array(errors).uniq.first(20)
        @info = info
        super(@errors.join(" ; "))
      end

      def with(**more) = self.class.new(errors, info: info.merge(more))
    end

    MARK_ORDER = %w[bold italic underline strike textStyle highlight link].freeze
    LINK = %r{\A(?:https?://[^\s<>"'`]+|mailto:[^\s<>"'`]+)\z}

    attr_reader :profile, :context, :root

    def self.parse(input, profile:, context: nil)
      new(input, profile: profile, context: context)
    end

    # Document vide du profil (un paragraphe vide).
    def self.empty(profile:, context: nil)
      parse({ "type" => "doc", "content" => [ { "type" => "paragraph" } ] }, profile: profile, context: context)
    end

    def initialize(input, profile:, context:)
      @profile = profile.to_s
      @spec = Schema.profile(@profile)
      # Restrictions facultatives du profil (profil « layout ») : attributs de textStyle permis, attributs de paragraphe.
      @text_style = @spec.fetch("text_style", %w[color font size])
      @block_attrs = @spec.fetch("block_attrs", true)
      @context = context&.to_s
      @allowed_variables = @context && Schema.context_variables(@context)
      raise ArgumentError, "contexte de variables inconnu : #{@context}" if @context && @allowed_variables.nil?

      @errors = []
      @chars = 0
      @images = 0
      raw = coerce(input)
      @root = raw && canonical_doc(raw)
      @errors << "rich_text.too_long" if @chars > @spec.fetch("text_chars")
      # Plafond de blocs du profil (profil « layout » : 10), paragraphes vides compris.
      @errors << "rich_text.too_many_blocks" if @spec["max_blocks"] && @root && @root["content"].size > @spec["max_blocks"]
      @errors << "rich_text.too_many_images" if @images > Schema.limits.fetch("images")
      raise Invalid.new(@errors, info: too_long_info) if @errors.any?

      RichText.deep_freeze(@root)
    end

    def too_long_info
      @errors.include?("rich_text.too_long") ? { code: "too_long", count: @chars, max: @spec.fetch("text_chars") } : {}
    end
    private :too_long_info

    def to_h = @root
    def to_json(*) = JSON.generate(@root)
    def sha256 = Digest::SHA256.hexdigest(to_json)
    def ==(other) = other.is_a?(Document) && other.to_h == to_h
    alias eql? ==
    def hash = to_h.hash

    # Nombre de caractères visibles (texte + une unité par variable).
    def text_length = @chars

    # Jugement unique du « vide » (config/rich_text_schema.yml, clé blank ; même règle que isBlank côté éditeur).
    def blank?
      !contains?("image") && !contains?("smartBlock") && self.class.blank_text?(plain_text)
    end

    def self.blank_text?(text)
      text.to_s.gsub(Schema.blank_pattern, "").empty?
    end

    # Texte brut sans mise en forme (recherche, longueur, contrôles) ; les variables s'écrivent {{clé}}.
    def plain_text
      collect_text(@root).squeeze("\n")
    end

    def variables = each_node.select { |n| n["type"] == "variable" }.map { |n| n.dig("attrs", "key") }.uniq
    def smart_blocks = each_node.select { |n| n["type"] == "smartBlock" }.map { |n| n.dig("attrs", "kind") }
    def images = each_node.select { |n| n["type"] == "image" }.map { |n| n["attrs"] }

    def contains?(type) = each_node.any? { |n| n["type"] == type }

    def each_node(node = @root, &block)
      return enum_for(:each_node, node) unless block

      yield node
      Array(node["content"]).each { |child| each_node(child, &block) }
    end

    private

    def coerce(input)
      json = input.is_a?(String) ? input : JSON.generate(input)
      if json.bytesize > Schema.limits.fetch("json_bytes")
        @errors << "rich_text.too_large"
        return nil
      end
      value = JSON.parse(json, max_nesting: (Schema.limits.fetch("depth") * 2) + 4)
      return value if value.is_a?(Hash) && value["type"] == "doc"

      @errors << "rich_text.not_a_document"
      nil
    rescue JSON::NestingError
      @errors << "rich_text.too_deep"
      nil
    rescue JSON::ParserError, JSON::GeneratorError, Encoding::UndefinedConversionError
      @errors << "rich_text.not_a_document"
      nil
    end

    def canonical_doc(raw)
      content = children(raw, %w[doc], allowed: @spec.fetch("blocks"), depth: 1)
      content = [ { "type" => "paragraph" } ] if content.empty?
      { "type" => "doc", "content" => content }
    end

    # Enfants d'un nœud, chacun canonique ; `allowed` = types permis à cette place.
    def children(node, path, allowed:, depth:)
      list = node["content"]
      return [] if list.nil?
      return invalid([], "rich_text.bad_content", path) unless list.is_a?(Array)
      return invalid([], "rich_text.too_deep", path) if depth > Schema.limits.fetch("depth")

      merge_texts(list.filter_map { |child| canonical(child, path, allowed, depth) })
    end

    def canonical(node, path, allowed, depth)
      return invalid(nil, "rich_text.bad_node", path) unless node.is_a?(Hash) && node["type"].is_a?(String)

      type = node["type"]
      here = path + [ type ]
      return invalid(nil, "rich_text.node_not_allowed:#{type}", here) unless allowed.include?(type)

      case type
      when "text" then text_node(node, here)
      when "hardBreak" then { "type" => "hardBreak" }
      when "horizontalRule", "pageBreak" then { "type" => type }
      when "variable" then variable_node(node, here)
      when "image" then image_node(node, here)
      when "smartBlock" then smart_block_node(node, here)
      else container_node(type, node, here, depth)
      end
    end

    def container_node(type, node, path, depth)
      spec = Schema.node(type) or return invalid(nil, "rich_text.node_not_allowed:#{type}", path)
      allowed = case spec["content"]
      when "inline" then @spec.fetch("inline")
      when Array then spec["content"]
      else []
      end
      allowed = allowed.select { |t| @spec.fetch("blocks").include?(t) || !top_level?(t) } if spec["content"].is_a?(Array)
      out = { "type" => type }
      attrs = attributes(type, node["attrs"], spec.fetch("attrs", {}), path)
      # Profil sans mise en forme de paragraphe : un alignement ou un retrait est refusé, jamais perdu en silence.
      attrs.each_key { |name| invalid(nil, "rich_text.bad_attr:#{type}.#{name}", path) } unless @block_attrs
      out["attrs"] = attrs if attrs.any? && @block_attrs
      content = children(node, path, allowed: allowed, depth: depth + 1)
      structural_check(type, content, path, attrs)
      out["content"] = content if content.any?
      out
    end

    # Les listes et tableaux imbriqués n'ont de sens que si le profil permet ces blocs.
    def top_level?(type) = %w[bulletList orderedList table blockquote].include?(type)

    def structural_check(type, content, path, attrs = {})
      case type
      when "heading"
        invalid(nil, "rich_text.bad_attr:heading.level", path) unless attrs["level"]
      when "bulletList", "orderedList"
        invalid(nil, "rich_text.empty_list", path) if content.empty?
      when "listItem", "tableCell", "tableHeader", "blockquote"
        invalid(nil, "rich_text.empty_container", path) if content.empty?
      when "table"
        invalid(nil, "rich_text.empty_table", path) if content.empty?
        invalid(nil, "rich_text.table_too_large", path) if content.size > Schema.limits.fetch("table_rows")
      when "tableRow"
        invalid(nil, "rich_text.empty_row", path) if content.empty?
        cols = content.sum { |cell| cell.dig("attrs", "colspan") || 1 }
        invalid(nil, "rich_text.table_too_large", path) if cols > Schema.limits.fetch("table_cols")
      end
    end

    def attributes(type, raw, spec, path)
      return {} if raw.nil?
      return invalid({}, "rich_text.bad_attrs", path) unless raw.is_a?(Hash)

      spec.keys.sort.each_with_object({}) do |name, out|
        value = raw[name]
        next if value.nil?

        rule = spec[name]
        checked = check_value(rule, value)
        if checked.nil?
          invalid(nil, "rich_text.bad_attr:#{type}.#{name}", path)
        elsif !default?(type, name, checked)
          out[name] = checked
        end
      end
    end

    def default?(type, name, value)
      case name
      when "textAlign" then value == "left"
      when "indent" then value.zero?
      when "colspan", "rowspan" then value == 1
      when "start" then value == 1
      else false
      end
    end

    # nil = valeur refusée.
    def check_value(rule, value)
      case rule
      when "align" then Schema.aligns.include?(value) ? value : nil
      when "indent" then Schema.indents.include?(value) ? value : nil
      when "width" then Schema.widths.include?(value) ? value : nil
      when Array then rule.include?(value) ? value : nil
      when Hash
        value.is_a?(Integer) && value.between?(rule.fetch("min"), rule.fetch("max")) ? value : nil
      end
    end

    def text_node(node, path)
      text = node["text"]
      return invalid(nil, "rich_text.bad_text", path) unless text.is_a?(String)

      text = text.delete("\u0000").unicode_normalize(:nfc)
      return nil if text.empty?

      @chars += text.length
      marks = marks(node["marks"], path)
      out = { "type" => "text", "text" => text }
      out["marks"] = marks if marks.any?
      out
    rescue ArgumentError, Encoding::CompatibilityError
      invalid(nil, "rich_text.bad_text", path)
    end

    def marks(raw, path)
      return [] if raw.nil?
      return invalid([], "rich_text.bad_marks", path) unless raw.is_a?(Array)

      seen = {}
      raw.each do |mark|
        type = mark.is_a?(Hash) && mark["type"]
        unless type.is_a?(String) && @spec.fetch("marks").include?(type)
          invalid(nil, "rich_text.mark_not_allowed:#{type.is_a?(String) ? type : '?'}", path)
          next
        end
        out = mark_value(type, mark["attrs"], path)
        seen[type] = out if out
      end
      MARK_ORDER.filter_map { |type| seen[type] }
    end

    def mark_value(type, attrs, path)
      attrs = {} if attrs.nil?
      return invalid(nil, "rich_text.bad_attrs", path) unless attrs.is_a?(Hash)

      case type
      when "link"
        href = attrs["href"]
        unless href.is_a?(String) && href.length <= Schema.limits.fetch("href_length") && href.match?(LINK)
          return invalid(nil, "rich_text.bad_link", path)
        end
        { "type" => "link", "attrs" => { "href" => href } }
      when "textStyle"
        style = {}
        { "color" => Schema.colors, "font" => Schema.fonts, "size" => Schema.sizes }.each do |name, table|
          value = attrs[name]
          next if value.nil?
          next invalid(nil, "rich_text.bad_attr:textStyle.#{name}", path) unless @text_style.include?(name)
          next invalid(nil, "rich_text.bad_attr:textStyle.#{name}", path) unless value.is_a?(String) && table.key?(value)

          style[name] = value
        end
        style.any? ? { "type" => "textStyle", "attrs" => style.sort.to_h } : nil
      when "highlight"
        color = attrs["color"] || "yellow"
        return invalid(nil, "rich_text.bad_attr:highlight.color", path) unless color.is_a?(String) && Schema.highlights.key?(color)

        { "type" => "highlight", "attrs" => { "color" => color } }
      else
        { "type" => type }
      end
    end

    def variable_node(node, path)
      key = node.dig("attrs", "key") if node["attrs"].is_a?(Hash)
      unless key.is_a?(String) && Schema.variables.key?(key) && (@allowed_variables.nil? || @allowed_variables.include?(key))
        return invalid(nil, "rich_text.unknown_variable:#{key.is_a?(String) ? key.first(60) : '?'}", path)
      end

      @chars += 1
      { "type" => "variable", "attrs" => { "key" => key } }
    end

    def image_node(node, path)
      attrs = node["attrs"].is_a?(Hash) ? node["attrs"] : {}
      asset, sha, alt = attrs.values_at("asset", "sha256", "alt")
      unless asset.is_a?(String) && asset.match?(HasPublicId::UUID_FORMAT) && sha.is_a?(String) && sha.match?(Schema::SHA256)
        return invalid(nil, "rich_text.bad_image", path)
      end

      alt = alt.is_a?(String) ? alt.delete("\u0000").first(Schema.limits.fetch("alt_length")) : ""
      width = attrs["width"].nil? ? 100 : check_value("width", attrs["width"])
      align = attrs["align"].nil? ? "center" : check_value(%w[left center right], attrs["align"])
      return invalid(nil, "rich_text.bad_image", path) if width.nil? || align.nil?

      @images += 1
      out = { "asset" => asset, "sha256" => sha }
      out["alt"] = alt if alt.present?
      out["width"] = width unless width == 100
      out["align"] = align unless align == "center"
      { "type" => "image", "attrs" => out.sort.to_h }
    end

    def smart_block_node(node, path)
      kind = node.dig("attrs", "kind") if node["attrs"].is_a?(Hash)
      return invalid(nil, "rich_text.bad_smart_block", path) unless kind.is_a?(String) && Schema.smart_blocks.key?(kind)

      { "type" => "smartBlock", "attrs" => { "kind" => kind } }
    end

    # Deux textes voisins aux mêmes marques n'en font qu'un (forme canonique).
    def merge_texts(list)
      list.each_with_object([]) do |node, out|
        previous = out.last
        if previous && previous["type"] == "text" && node["type"] == "text" && previous["marks"] == node["marks"]
          out[-1] = previous.merge("text" => previous["text"] + node["text"])
        else
          out << node
        end
      end
    end

    def collect_text(node)
      case node["type"]
      when "text" then node["text"]
      when "hardBreak" then "\n"
      when "variable" then "{{#{node.dig('attrs', 'key')}}}"
      when "paragraph", "heading" then Array(node["content"]).map { |c| collect_text(c) }.join + "\n"
      else Array(node["content"]).map { |c| collect_text(c) }.join
      end
    end

    def invalid(value, error, _path)
      @errors << error
      value
    end
  end
end
