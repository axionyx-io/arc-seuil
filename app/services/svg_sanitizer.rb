# frozen_string_literal: true

# Assainit un logo SVG déposé par un administrateur (ADM-06, plan du lot 1 §4.5) avant stockage : liste
# blanche d'éléments et d'attributs (sans `style`, dont les échappements CSS échappent au contrôle), aucun script, aucun objet étranger, aucune animation (qui peut réécrire
# un lien), aucun lien sortant ni `javascript:`/`data:`, aucune entité ni DTD (analyse sans réseau ni
# substitution). Retourne le SVG nettoyé, ou nil s'il n'est pas un SVG lisible.
module SvgSanitizer
  ELEMENTS = %w[svg g path rect circle ellipse line polyline polygon text tspan textPath defs linearGradient
                radialGradient stop title desc clipPath mask use symbol pattern].freeze
  ATTRIBUTES = %w[id class viewBox width height x y x1 x2 y1 y2 cx cy r rx ry d points fill fill-opacity fill-rule
                  stroke stroke-width stroke-linecap stroke-linejoin stroke-opacity stroke-dasharray opacity transform
                  offset stop-color stop-opacity gradientUnits gradientTransform clip-path clip-rule mask
                  font-family font-size font-weight text-anchor dominant-baseline letter-spacing href xmlns
                  version preserveAspectRatio patternUnits role aria-label xml:space].freeze
  # Plafonds contre les SVG « bombes » (rendu exponentiel par <use> imbriqués, documents géants).
  MAX_ELEMENTS = 2000
  MAX_USES = 12
  DANGEROUS_VALUE = /javascript:|data:|vbscript:|expression\s*\(|url\s*\(\s*['"]?\s*(?!#)/i
  # Feuille <style> d'un logo exporté (Illustrator : `.st0{fill:#FFFFFF;}`, refonte visuelle 27/11, point 23) : seules
  # les règles de CLASSE simples, aux propriétés de peinture et aux valeurs sûres (couleur hexadécimale ou nommée,
  # nombre, none), sont recopiées en attributs de présentation ; la feuille est ensuite retirée comme avant. Jamais une
  # URL, une fonction, un @import ou un autre sélecteur ; un attribut déjà posé sur l'élément n'est jamais écrasé.
  CSS_RULE = /([^{}]{1,300})\{([^{}]{0,500})\}/
  CLASS_SELECTOR = /\A\.([A-Za-z_][\w-]{0,63})\z/
  PAINT_PROPERTIES = %w[fill fill-opacity fill-rule stroke stroke-width stroke-opacity stroke-linecap stroke-linejoin opacity].freeze
  PAINT_VALUE = /\A(?:#[0-9a-f]{3}(?:[0-9a-f]{3})?|[a-z]{3,20}|\d{1,4}(?:\.\d{1,4})?(?:px)?|\.\d{1,4})\z/i

  module_function

  def call(source)
    doc = Nokogiri::XML(source.to_s) { |config| config.strict.nonet }
    root = doc.root
    return nil if root.nil? || root.name != "svg"

    return nil if root.xpath("descendant-or-self::*").size > MAX_ELEMENTS
    return nil if root.xpath("descendant::*[local-name()='use']").size > MAX_USES

    apply_class_styles(root)
    clean(root)
    root.to_xml
  rescue Nokogiri::XML::SyntaxError
    nil
  end

  def apply_class_styles(root)
    rules = {}
    root.xpath("descendant::*[local-name()='style']").each do |style|
      css = style.text.gsub(%r{/\*.*?\*/}m, "")
      css.scan(CSS_RULE) do |selectors, body|
        names = selectors.split(",").map { |selector| selector.strip[CLASS_SELECTOR, 1] }
        next if names.empty? || names.any?(&:nil?) # `path.d`, `#id`, `.a .b`, `@import`… : ignorés

        declarations = body.split(";").filter_map do |declaration|
          property, value = declaration.split(":", 2).map { |part| part.to_s.strip }
          [ property.downcase, value.downcase ] if PAINT_PROPERTIES.include?(property.to_s.downcase) && value.to_s.match?(PAINT_VALUE)
        end
        names.each { |name| (rules[name] ||= {}).merge!(declarations.to_h) }
      end
    end
    return if rules.empty?

    root.xpath("descendant-or-self::*[@class]").each do |element|
      painted = element["class"].split.filter_map { |name| rules[name] }.reduce({}, :merge)
      painted.each { |property, value| element[property] = value unless element.key?(property) }
    end
  end

  def clean(node)
    node.children.each do |child|
      if child.element? && ELEMENTS.include?(child.name)
        clean(child)
      elsif child.text? || child.cdata?
        next
      else
        child.remove # script, foreignObject, image, animate, set, commentaires, instructions…
      end
    end
    node.attribute_nodes.each { |attr| attr.remove unless allowed?(attr) }
  end

  def allowed?(attr)
    name = attr.namespace&.prefix == "xlink" ? "href" : attr.name
    return false unless ATTRIBUTES.include?(name)
    return false if name.start_with?("on") || attr.value.match?(DANGEROUS_VALUE)
    return attr.value.start_with?("#") if name == "href"

    true
  end
end
