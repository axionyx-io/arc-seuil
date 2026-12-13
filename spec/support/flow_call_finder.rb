# frozen_string_literal: true

require "prism"

# Lecture de l'arbre syntaxique (Prism) pour spec/models/visitor_type_flow_callers_spec.rb (décision Axionyx 03/12
# 00h38 : relevé de tous les appelants du parcours en liste) : relève dans app/, lib/ et db/ chaque appel à flow, flow=, flow_rules, flow_rules=,
# screen?, skipped_screens, safety_content? (lecture ou écriture du parcours en liste d'un type), et tout appel dynamique
# (send, public_send…) qui nommerait l'une de ces méthodes, avec le fichier, la ligne et la méthode qui l'entoure.
# Prism ne connaît pas le type du receveur : la règle porte sur le NOM, et la liste blanche dit où et pourquoi.
class FlowCallFinder < Prism::Visitor
  ROOTS = %w[app lib db].freeze
  NAMES = %i[flow flow= flow_rules flow_rules= screen? skipped_screens safety_content?].freeze
  DYNAMIC = %i[send public_send __send__ method instance_method try].freeze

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
    @defs = []
    super()
  end

  def visit_def_node(node)
    @defs.push(node.receiver ? "self.#{node.name}" : node.name.to_s)
    super
  ensure
    @defs.pop
  end

  def visit_call_node(node)
    record(node, node.name) if NAMES.include?(node.name)
    record(node, :"dynamic:#{dynamic_name(node)}") if DYNAMIC.include?(node.name) && dynamic_name(node)
    super
  end

  private

  # Nom littéral passé à send / public_send / method…, s'il est l'une des méthodes surveillées.
  def dynamic_name(node)
    first = node.arguments&.arguments&.first
    name = first.respond_to?(:unescaped) ? first.unescaped.to_sym : nil
    NAMES.include?(name) ? name : nil
  end

  def record(node, name)
    @calls << { path: @path, line: node.location.start_line, name: name, method: @defs.last, receiver: node.receiver&.slice,
                where: "#{@path}:#{node.location.start_line}", source: node.slice.lines.first.strip }
  end
end
