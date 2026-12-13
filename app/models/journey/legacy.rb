# frozen_string_literal: true

module Journey
  # Reprise d'un parcours en liste (VisitorType#flow) et de ses règles « sauter l'écran si le champ vaut » (ADM-14)
  # en document v1 : une chaîne d'étapes, et devant chaque écran visé, un aiguillage par règle dont la voie « vaut »
  # mène après l'écran. Le chemin obtenu est exactement flow moins skipped_screens, pour toute réponse.
  module Legacy
    module_function

    # Règles qui peuvent encore s'appliquer, au sens de FormAnswers (seuls les champs existants arrivent dans les
    # réponses ; oui/non en booléen, liste parmi ses options) : une règle sur un champ supprimé depuis, ou sur une
    # valeur qu'aucune réponse ne peut plus prendre, ne déclenchait jamais skipped_screens ; l'abandonner ne change aucun
    # chemin (m1, spec/db/migrate_visitor_type_flows_to_journeys_spec.rb). fields : Validator.fields_for.
    def usable_rules(flow_rules, fields)
      Array(flow_rules).select do |rule|
        field = rule.is_a?(Hash) && !fields.dig(rule["field"], "standard") ? fields[rule["field"]] : nil
        next false unless field

        case field["kind"]
        when "boolean" then [ true, false ].include?(rule["equals"])
        when "list" then Array(field["options"]).include?(rule["equals"])
        else true # texte ou date : une réponse peut encore valoir la valeur ; gardée (le validateur la signalera)
        end
      end
    end

    # Parcours actuel d'un type tel que l'écran du type le décrit (flow + règles qui peuvent encore s'appliquer).
    def from(visitor_type)
      document_for(visitor_type.flow, usable_rules(visitor_type.flow_rules, Validator.fields_for(visitor_type)))
    end

    def document_for(flow, flow_rules)
      flow = Array(flow)
      rules = Array(flow_rules).select { |rule| flow.include?(rule["skip"]) }
      branches = flow.to_h { |screen| [ screen, rules.each_with_index.select { |rule, _| rule["skip"] == screen } ] }
      entry = ->(index) { index >= flow.size ? "end" : (branches[flow[index]].first&.then { |_, i| "rule_#{i + 1}" } || flow[index]) }

      nodes = [ { "id" => "start", "kind" => "start" } ]
      edges = [ { "from" => "start", "to" => entry.(0) } ]
      flow.each_with_index do |screen, index|
        chain = branches[screen]
        chain.each_with_index do |(rule, number), position|
          id = "rule_#{number + 1}"
          nodes << { "id" => id, "kind" => "branch", "condition" => { "source" => "answer", "field" => rule["field"] } }
          edges << { "from" => id, "to" => entry.(index + 1), "when" => { "equals" => rule["equals"] } }
          edges << { "from" => id, "to" => chain[position + 1]&.then { |_, n| "rule_#{n + 1}" } || screen }
        end
        nodes << { "id" => screen, "kind" => "step", "step" => screen }
        edges << { "from" => screen, "to" => entry.(index + 1) }
      end
      nodes << { "id" => "end", "kind" => "end" }
      { "version" => VERSION, "nodes" => nodes, "edges" => edges }
    end
  end
end
