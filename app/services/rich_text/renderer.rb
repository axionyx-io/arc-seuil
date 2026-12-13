# frozen_string_literal: true

module RichText
  # Socle commun des rendus (ADR-0030 §2) : parcours de l'arbre canonique, valeurs des variables, images et blocs
  # intelligents fournis par l'appelant. Un rendu ne reçoit QUE des documents passés par Document.parse.
  #
  # - values : { "visitor.name" => "Camille Exempla", … } ; une variable sans valeur s'écrit vide (jamais « {{…}} ») et
  #   emporte l'espace qui l'isolait (« Bonjour {{prénom}}, … » → « Bonjour, … », jamais de double espace ni d'espace
  #   devant la ponctuation ; revue de code pi15-m2) : même arbre élagué pour TOUS les rendus (texte, HTML, e-mail, PDF).
  # - assets : ->(public_id, sha256) { { content_type:, data: } | nil } ; une image introuvable ou dont l'empreinte ne
  #   correspond plus est omise (son texte de remplacement reste lisible).
  # - smart_blocks : { "visit_details" => <contenu propre au rendu> } ; un bloc sans contenu est omis.
  class Renderer
    def self.render(document, **options) = new(document, **options).render

    def initialize(document, values: {}, assets: nil, smart_blocks: {})
      raise ArgumentError, "RichText::Document attendu" unless document.is_a?(Document)

      @document = document
      @values = values.to_h.transform_keys(&:to_s)
      @root = prune_empty_variables(document.to_h)
      @assets = assets
      @smart_blocks = smart_blocks.to_h.transform_keys(&:to_s)
    end

    private

    def value_of(key) = @values[key].to_s

    # Arbre sans les variables vides (voir l'en-tête) ; inchangé, et le même objet, si aucune variable n'est vide.
    SPACE = "[ \u00A0\u202F]" # espace, insécable, fine insécable

    def prune_empty_variables(node)
      return node unless node.is_a?(Hash) && node["content"].is_a?(Array)

      children = node["content"].map { |child| prune_empty_variables(child) }
      return node.merge("content" => children) if children.none? { |c| empty_variable?(c) } && children.each_with_index.all? { |c, i| c.equal?(node["content"][i]) }

      node.merge("content" => without_empty_variables(children))
    end

    def empty_variable?(node) = node.is_a?(Hash) && node["type"] == "variable" && value_of(node.dig("attrs", "key")).strip.empty?

    def without_empty_variables(children)
      children.each_with_index.with_object([]) do |(child, i), kept|
        next kept << child unless empty_variable?(child)

        before = kept.last
        j = ((i + 1)...children.size).find { |k| !empty_variable?(children[k]) }
        after = j && children[j]
        after_text = after.is_a?(Hash) && after["type"] == "text" ? after["text"].to_s : ""
        # Espace ordinaire OU insécable : l'éditeur du navigateur pose un U+00A0 à côté d'une donnée (geste tôt du 08/12,
        # au revoir « Bonne route  MERCI » : « route\u00A0 », donnée, « \u00A0 »).
        if before.is_a?(Hash) && before["type"] == "text" && before["text"].to_s.match?(/#{SPACE}\z/o) && (after.nil? || after_text.match?(/\A(?:#{SPACE}|[,.])/o) || after["type"] == "hardBreak")
          kept[-1] = before.merge("text" => before["text"].to_s.sub(/#{SPACE}\z/o, ""))
        elsif (before.nil? || before["type"] == "hardBreak") && after_text.match?(/\A#{SPACE}/o)
          children[j] = after.merge("text" => after_text.sub(/\A#{SPACE}/o, "")) # lu plus loin par ce même parcours
        end
      end.reject { |c| c.is_a?(Hash) && c["type"] == "text" && c["text"].to_s.empty? }
    end

    def asset(attrs)
      return nil unless @assets

      found = @assets.call(attrs["asset"], attrs["sha256"])
      found && found[:data].present? && Digest::SHA256.hexdigest(found[:data]) == attrs["sha256"] ? found : nil
    end

    def heading_tag(level) = "h#{level + 1}" # la page a déjà son h1 (même règle que SafeMarkdown)

    # Ordre d'imbrication des marques au rendu, de l'extérieur vers l'intérieur (le lien enveloppe tout).
    NESTING = %w[link textStyle highlight bold italic underline strike].freeze

    # Contenu en ligne avec marques imbriquées comme le fait ProseMirror : deux textes voisins qui partagent une marque
    # partagent la même balise (« **gras _italique_** » → <strong>gras <em>italique</em></strong>).
    def serialize_inline(nodes)
      out = +""
      stack = []
      Array(nodes).each do |node|
        marks = Array(node["marks"]).sort_by { |m| NESTING.index(m["type"]) || NESTING.size }
        keep = 0
        keep += 1 while keep < stack.size && keep < marks.size && stack[keep] == marks[keep]
        stack[keep..].reverse_each { |mark| out << close_mark(mark) }
        stack = stack[0...keep]
        marks[keep..].each do |mark|
          out << open_mark(mark)
          stack << mark
        end
        out << leaf(node)
      end
      stack.reverse_each { |mark| out << close_mark(mark) }
      out
    end

    # Un élément de liste fait d'un seul paragraphe simple se rend sans <p> (même structure que SafeMarkdown).
    def single_paragraph(item)
      content = Array(item["content"])
      content.size == 1 && content.first["type"] == "paragraph" && content.first["attrs"].nil? ? content.first : nil
    end
  end
end
