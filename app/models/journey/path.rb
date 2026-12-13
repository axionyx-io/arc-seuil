# frozen_string_literal: true

module Journey
  # Chemin joué pour un contexte : la liste des étapes, dans l'ordre, du début à la fin du graphe.
  # Contexte : { answers: { champ => valeur typée }, facts: { "returning" => true, "locale" => "de", … } }.
  # Une réponse absente ne prend aucune voie conditionnelle (même règle que lib/flowRules.ts) : on suit le « sinon ».
  module Path
    module_function

    def for(document, context = {}) = nodes_for(document, context).map { |node| node["step"] }

    # Étapes jouées (les nœuds, réglages compris). Règlement dû (fait policy_due vrai, KIO-05) : si le chemin évite toute
    # étape « policy », la première étape « policy » du document (ordre des nœuds) est remise juste avant le
    # récapitulatif ; sans étape « policy » dans le document, rien. Même règle dans lib/journey.ts (stepsFor).
    def nodes_for(document, context = {})
      raise InvalidDocument, "journey: malformed document" unless Journey.well_formed?(document)

      graph = Graph.new(document)
      context = context.to_h.transform_keys(&:to_s)
      values = { "answer" => context["answers"].to_h.transform_keys(&:to_s), "fact" => context["facts"].to_h.transform_keys(&:to_s) }
      starts = graph.ids_of("start")
      raise InvalidDocument, "journey: #{starts.size} start nodes" unless starts.one?

      current = starts.first
      steps = []
      (graph.nodes.size + 1).times do
        node = graph.node(current) or raise InvalidDocument, "journey: unknown node #{current}"
        case node["kind"]
        when "end" then return with_due_policy(document, steps, values["fact"])
        when "step" then steps << node
        end
        current = next_id(graph, node, values)
      end
      raise InvalidDocument, "journey: no end reached"
    rescue KeyError, NoMethodError, TypeError => e # document mal formé
      raise InvalidDocument, "journey: #{e.message}"
    end

    def with_due_policy(document, steps, facts)
      return steps unless facts["policy_due"] == true && steps.none? { |node| node["step"] == "policy" }

      policy = document["nodes"].find { |node| node["kind"] == "step" && node["step"] == "policy" } or return steps
      steps.insert(steps.rindex { |node| node["step"] == Steps::LAST } || steps.size, policy)
    end

    def next_id(graph, node, values)
      edges = graph.outgoing(node["id"])
      edge = if node["kind"] == "branch"
        known = values.fetch(node.dig("condition", "source"), {})
        key = node.dig("condition", "field") || node.dig("condition", "fact")
        edges.find { |e| e.key?("when") && known.key?(key) && known[key] == e.dig("when", "equals") } || edges.find { |e| !e.key?("when") }
      else
        edges.first
      end
      edge or raise InvalidDocument, "journey: dead end at #{node["id"]}"
      edge["to"]
    end
  end
end
