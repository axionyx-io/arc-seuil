# frozen_string_literal: true

module Journey
  # Refuse un parcours impossible. Chaque erreur est { key: "journey.errors.<code>", details: {…} } : l'éditeur la dit
  # en clair dans la langue de l'administrateur et désigne le nœud fautif. Les contrôles de graphe ne tournent que sur
  # un document bien formé ; ils raisonnent par accessibilité (jamais en énumérant les chemins, qui peuvent être 2^20).
  class Validator
    MAX_NODES = 60
    MAX_BRANCHES = 20
    # Plafonds de taille (m2) : arêtes, réglages d'une étape et document entier, en octets de JSON.
    MAX_EDGES = 200
    MAX_SETTINGS_BYTES = 4096
    MAX_DOCUMENT_BYTES = 65_536
    ID = /\A[a-z0-9][a-z0-9_-]{0,39}\z/i
    NODE_KEYS = { "start" => %w[id kind], "end" => %w[id kind], "step" => %w[id kind step settings], "branch" => %w[id kind condition] }.freeze

    # Champs d'un type tels que le validateur les lit : { clé => { "kind", "options", "standard" } }.
    def self.fields_for(visitor_type)
      visitor_type.form_fields.to_h do |field|
        [ field.key, { "kind" => field.kind, "options" => field.kind == "list" ? field.option_values : [], "standard" => field.standard? } ]
      end
    end

    # fields : champs du type (Validator.fields_for) ; sans eux, les champs cités ne sont pas vérifiés.
    def initialize(document, fields: nil)
      @document = document
      @fields = fields
    end

    def valid? = errors.empty?

    def self.bytes(value) = JSON.generate(value).bytesize

    def errors
      @errors ||= begin
        @list = []
        check_shape && check_counts && check_graph
        @list
      end
    end

    private

    def add(code, **details)
      @list << { key: "journey.errors.#{code}", details: details }
      false
    end

    # --- Forme -------------------------------------------------------------------------------------------------------

    def check_shape
      doc = @document
      return add(:malformed) unless doc.is_a?(Hash) && doc["nodes"].is_a?(Array) && doc["edges"].is_a?(Array)
      return add(:document_too_large, max: MAX_DOCUMENT_BYTES) if self.class.bytes(doc) > MAX_DOCUMENT_BYTES
      return add(:version) unless doc["version"] == VERSION
      return add(:too_many_nodes, max: MAX_NODES) if doc["nodes"].size > MAX_NODES
      return add(:too_many_edges, max: MAX_EDGES) if doc["edges"].size > MAX_EDGES

      ids = Set.new
      doc["nodes"].each do |node|
        next add(:malformed) unless node.is_a?(Hash) && node["id"].is_a?(String) && node["id"].match?(ID)
        next add(:duplicate_id, node: node["id"]) unless ids.add?(node["id"])

        check_node(node)
      end
      return add(:too_many_branches, max: MAX_BRANCHES) if doc["nodes"].count { |n| n.is_a?(Hash) && n["kind"] == "branch" } > MAX_BRANCHES

      kinds = doc["nodes"].select { |n| n.is_a?(Hash) }.to_h { |n| [ n["id"], n["kind"] ] }
      doc["edges"].each { |edge| check_edge(edge, kinds) }
      @list.empty?
    end

    def check_node(node)
      id = node["id"]
      return add(:unknown_kind, node: id) unless KINDS.include?(node["kind"])
      return add(:malformed, node: id) unless (node.keys - NODE_KEYS[node["kind"]]).empty?

      case node["kind"]
      when "step"
        return add(:unknown_step, node: id) unless Steps::CATALOG.key?(node["step"])

        settings = node["settings"]
        return add(:malformed, node: id) unless settings.nil? || settings.is_a?(Hash)

        add(:settings_too_large, node: id, max: MAX_SETTINGS_BYTES) if settings && self.class.bytes(settings) > MAX_SETTINGS_BYTES
      when "branch"
        check_condition(node)
      end
    end

    def check_condition(node)
      condition = node["condition"]
      valid = condition.is_a?(Hash) &&
              ((condition.keys.sort == %w[field source] && condition["source"] == "answer" && condition["field"].is_a?(String)) ||
               (condition.keys.sort == %w[fact source] && condition["source"] == "fact" && Steps::FACTS.key?(condition["fact"])))
      return add(:condition, node: node["id"]) unless valid
      return unless @fields && condition["source"] == "answer"

      field = @fields[condition["field"]]
      return add(:unknown_field, node: node["id"], field: condition["field"]) unless field

      add(:field_kind, node: node["id"], field: condition["field"]) if field["standard"] || !%w[boolean list].include?(field["kind"])
    end

    def check_edge(edge, kinds)
      return add(:malformed) unless edge.is_a?(Hash) && (edge.keys - %w[from to when]).empty?
      return add(:unknown_node, node: edge["from"].to_s) unless kinds.key?(edge["from"])
      return add(:unknown_node, node: edge["to"].to_s) unless kinds.key?(edge["to"])
      return true unless edge.key?("when")
      return add(:when_outside_branch, node: edge["from"]) unless kinds[edge["from"]] == "branch"

      equals = edge["when"].is_a?(Hash) && edge["when"].keys == [ "equals" ] ? edge["when"]["equals"] : nil
      add(:malformed, node: edge["from"]) unless equals.is_a?(String) || [ true, false ].include?(equals)
    end

    # --- Nombre d'issues ---------------------------------------------------------------------------------------------

    def check_counts
      @graph = Graph.new(@document)
      add(:start_count) unless @graph.ids_of("start").one?
      add(:end_count) unless @graph.ids_of("end").one?
      @graph.nodes.each_value do |node|
        id = node["id"]
        out = @graph.outgoing(id)
        case node["kind"]
        when "start", "step" then add(:step_exits, node: id) unless out.one?
        when "end" then add(:step_exits, node: id) unless out.empty?
        when "branch" then check_branch_exits(node, out)
        end
      end
      @graph.ids_of("start").each { |id| add(:step_exits, node: id) if @graph.incoming(id).any? }
      @list.empty?
    end

    def check_branch_exits(node, out)
      id = node["id"]
      add(:branch_else, node: id) unless out.count { |edge| !edge.key?("when") } == 1 && out.size >= 2
      values = out.filter_map { |edge| edge.dig("when", "equals") if edge.key?("when") }
      add(:branch_duplicate_value, node: id) unless values.uniq.size == values.size
      values.each { |value| add(:value, node: id, value: value.to_s) unless value_allowed?(node["condition"], value) }
    end

    def value_allowed?(condition, value)
      if condition["source"] == "fact"
        Steps::FACTS[condition["fact"]] == :locale ? Tenant::SUPPORTED_LOCALES.include?(value) : [ true, false ].include?(value)
      elsif @fields && (field = @fields[condition["field"]])
        field["kind"] == "boolean" ? [ true, false ].include?(value) : Array(field["options"]).include?(value)
      else
        true
      end
    end

    # --- Graphe ------------------------------------------------------------------------------------------------------

    def check_graph
      start = @graph.ids_of("start").first
      finish = @graph.ids_of("end").first
      return add(:cycle) if cyclic?

      reachable = @graph.reachable(start)
      @graph.nodes.each_key do |id|
        next if id == start

        add(:unreachable, node: id) unless reachable.include?(id) && (id == finish || @graph.reachable(id).include?(finish))
      end
      return false unless @list.empty?

      check_required(start, finish)
      check_order(start, finish)
      check_repeats
      check_answers_after_form(start)
      @list.empty?
    end

    def cyclic?
      pending = @graph.nodes.keys.to_h { |id| [ id, @graph.incoming(id).size ] }
      queue = pending.select { |_, count| count.zero? }.keys
      done = 0
      until queue.empty?
        id = queue.shift
        done += 1
        @graph.outgoing(id).each { |edge| queue << edge["to"] if (pending[edge["to"]] -= 1).zero? }
      end
      done < @graph.nodes.size
    end

    def step_ids(step) = @graph.nodes.values.select { |node| node["step"] == step }.map { |node| node["id"] }

    # Une étape obligatoire est sur chaque chemin si, sans elle, la fin n'est plus atteignable.
    def check_required(start, finish)
      Steps::REQUIRED.each do |step|
        add(:required_step, step: step) if @graph.reachable(start, blocked: step_ids(step)).include?(finish)
      end
    end

    # Identité en tête : sans passer par elle, aucune étape n'est atteignable. Récapitulatif à la fin : la fin n'est
    # précédée que de lui, et lui ne mène qu'à la fin.
    def check_order(_start, finish)
      before_identity = @graph.reachable(@graph.ids_of("start").first, blocked: step_ids(Steps::FIRST))
      first_wrong = before_identity.find { |id| @graph.node(id)["kind"] == "step" }
      add(:identity_first, node: first_wrong) if first_wrong

      last_ok = @graph.incoming(finish).all? { |edge| @graph.node(edge["from"])["step"] == Steps::LAST } &&
                step_ids(Steps::LAST).all? { |id| @graph.outgoing(id).map { |edge| edge["to"] } == [ finish ] }
      add(:summary_last) unless last_ok
    end

    def check_repeats
      @graph.nodes.values.select { |node| node["kind"] == "step" }.group_by { |node| node["step"] }.each do |step, nodes|
        next if nodes.one?

        ids = nodes.map { |node| node["id"] }
        ids.each do |id|
          (@graph.reachable(id) & ids).each { |later| add(:step_repeated, step: step, node: later) }
        end
      end
    end

    def check_answers_after_form(start)
      before_form = @graph.reachable(start, blocked: step_ids(Steps::ANSWERS_FROM))
      @graph.nodes.each_value do |node|
        next unless node["kind"] == "branch" && node.dig("condition", "source") == "answer" && before_form.include?(node["id"])

        add(:answer_before_form, node: node["id"])
      end
    end
  end
end
