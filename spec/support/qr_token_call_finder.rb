# frozen_string_literal: true

require "prism"

# Lecture de l'arbre syntaxique (Prism) pour spec/models/qr_token_origin_callers_spec.rb : relève dans app/ et lib/
# chaque appel à QrToken.arrival, à QrToken.generate pour la finalité :arrival (ou calculée), et tout appel dynamique
# à QrToken, avec le fichier, la ligne et la présence de `origin:`.
class QrTokenCallFinder < Prism::Visitor
  ROOTS = %w[app lib].freeze
  DYNAMIC = %i[send public_send __send__ method instance_method].freeze
  OWN_FILE = "app/models/qr_token.rb"

  attr_reader :calls

  def self.scan
    ROOTS.flat_map { |root| Dir.glob(Rails.root.join(root, "**/*.{rb,rake}")) }.sort.flat_map do |file|
      relative = Pathname(file).relative_path_from(Rails.root).to_s
      finder = new(relative)
      Prism.parse_file(file).value.accept(finder)
      finder.calls
    end
  end

  def initialize(path)
    @path = path
    @calls = []
    super()
  end

  def visit_call_node(node)
    record(node) if qr_token_receiver?(node)
    super
  end

  private

  def qr_token_receiver?(node)
    receiver = node.receiver
    return @path == OWN_FILE if receiver.nil? || receiver.is_a?(Prism::SelfNode)

    (receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)) && receiver.name == :QrToken
  end

  def record(node)
    kind = kind_of(node)
    return unless kind

    @calls << { where: "#{@path}:#{node.location.start_line}", kind: kind, origin: origin_keyword?(node), source: node.slice.lines.first.strip }
  end

  def kind_of(node)
    return :arrival if node.name == :arrival
    # Finalité :arrival, ou calculée (non littérale) : l'origine est exigée.
    return :arrival if node.name == :generate && [ :arrival, nil ].include?(first_argument_symbol(node))

    :dynamic if DYNAMIC.include?(node.name)
  end

  def first_argument_symbol(node)
    first = node.arguments&.arguments&.first
    first.is_a?(Prism::SymbolNode) ? first.unescaped.to_sym : nil
  end

  def origin_keyword?(node)
    Array(node.arguments&.arguments).any? do |argument|
      argument.is_a?(Prism::KeywordHashNode) &&
        argument.elements.any? { |element| element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode) && element.key.unescaped == "origin" }
    end
  end
end
