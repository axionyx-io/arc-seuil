# frozen_string_literal: true

module Journey
  # Index d'un document déjà bien formé : nœuds par id, arêtes sortantes et entrantes, accessibilité.
  class Graph
    attr_reader :nodes

    def initialize(document)
      @nodes = document.fetch("nodes").to_h { |node| [ node["id"], node ] }
      @out = Hash.new { |hash, key| hash[key] = [] }
      @in = Hash.new { |hash, key| hash[key] = [] }
      document.fetch("edges").each do |edge|
        @out[edge["from"]] << edge
        @in[edge["to"]] << edge
      end
    end

    def node(id) = @nodes[id]
    def outgoing(id) = @out[id]
    def incoming(id) = @in[id]
    def ids_of(kind) = @nodes.values.select { |node| node["kind"] == kind }.map { |node| node["id"] }

    # Nœuds atteignables depuis `from` (exclus : `from` lui-même s'il n'est pas sur une boucle), sans traverser `blocked`.
    def reachable(from, blocked: [])
      seen = Set.new
      stack = @out[from].map { |edge| edge["to"] }
      until stack.empty?
        id = stack.pop
        next if seen.include?(id) || blocked.include?(id)

        seen << id
        stack.concat(@out[id].map { |edge| edge["to"] })
      end
      seen
    end
  end
end
