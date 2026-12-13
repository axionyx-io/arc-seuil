# frozen_string_literal: true

# Contenu riche (ADR-0030) : schéma SeuilDoc, validation, rendus, import du Markdown existant.
module RichText
  module_function

  # Gèle récursivement un arbre JSON (hachages, tableaux, chaînes).
  def deep_freeze(value)
    case value
    when Hash then value.each_value { |v| deep_freeze(v) }
    when Array then value.each { |v| deep_freeze(v) }
    end
    value.freeze
  end
end
