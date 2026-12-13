# frozen_string_literal: true

module Journey
  # Le parcours que le serveur sert à la tablette et rejoue pour la juger (E4/E5, ADR-0032, E-M1 b). JAMAIS le brouillon :
  # 1. la part « journeys » de la version publiée de la tablette (KioskPublication, ADR-0031) : par type, la version
  #    figée désignée par public_id, retenue seulement si son empreinte est celle de la part ;
  # 2. sinon (aucune version publiée, ou socle pas encore présent dans la branche) : le parcours ACTUEL du type, tel que
  #    son écran le décrit (Journey::Legacy.from) ; jamais une version figée qui ne serait plus à jour.
  module Published
    Source = Data.define(:document, :version) do
      # Étapes présentes quelque part dans le document (tous chemins confondus), dans l'ordre d'un parcours topologique
      # STABLE (revue p14-d) : de start vers end, les voies d'un aiguillage dans l'ordre de ses arêtes (Kahn, file
      # d'attente), sans doublon ; identité en tête, récapitulatif à la fin. C'est le `flow` servi aux tablettes d'avant
      # la V2, qui jouent les étapes en liste. Un nœud hors d'atteinte (document invalide) suit, dans l'ordre d'écriture.
      def steps
        nodes = document["nodes"].to_h { |node| [ node["id"], node ] }
        ordered = Published.topological(nodes, document["edges"]).filter_map { |id| nodes[id]&.dig("step") if nodes[id]["kind"] == "step" }
        ordered = (ordered + document["nodes"].filter_map { |node| node["step"] if node["kind"] == "step" }).uniq
        ([ "identity" ] & ordered) + (ordered - %w[identity summary]) + ([ "summary" ] & ordered)
      end
    end

    module_function

    # Ordre topologique stable depuis « start » : un nœud sort de la file quand toutes ses arêtes entrantes (depuis des
    # nœuds atteints) sont passées ; ses successeurs entrent dans l'ordre de ses arêtes.
    def topological(nodes, edges)
      out = Hash.new { |hash, key| hash[key] = [] }
      edges.each { |edge| out[edge["from"]] << edge["to"] if nodes.key?(edge["from"]) && nodes.key?(edge["to"]) }
      reached = Set.new
      stack = [ "start" ]
      until stack.empty?
        id = stack.pop
        next unless reached.add?(id)

        stack.concat(out[id])
      end
      indegree = Hash.new(0)
      reached.each { |id| out[id].each { |to| indegree[to] += 1 } }
      queue = reached.include?("start") ? [ "start" ] : []
      order = []
      until queue.empty?
        id = queue.shift
        order << id
        out[id].each do |to|
          indegree[to] -= 1
          queue << to if indegree[to].zero?
        end
      end
      order
    end

    def for(visitor_type, site_tenant: nil)
      from_release(visitor_type, site_tenant) || Source.new(document: Legacy.from(visitor_type), version: nil)
    end

    # Les parcours servis de plusieurs types d'un coup (premier affichage de la tablette, KioskConfiguration, E6 : +18 %
    # côté serveur quand chaque type relisait la part et sa version) : { visitor_type.id => Source }, chacun ÉGAL à
    # for(type, site_tenant:) (spec/models/journey/published_for_many_spec.rb). Part lue une fois, versions en une requête.
    def for_many(visitor_types, site_tenant: nil)
      types = visitor_types.to_a
      released = from_releases(types, site_tenant)
      types.to_h { |type| [ type.id, released[type.id] || Source.new(document: Legacy.from(type), version: nil) ] }
    end

    def from_release(visitor_type, site_tenant)
      from_releases([ visitor_type ], site_tenant)[visitor_type.id]
    end

    # Seule voie vers la version publiée (un type ou plusieurs) : entrée de la part (ou dernière publication citant un type
    # retiré), version figée du MÊME type, empreinte égale à celle de la part, document bien formé ; sinon rien (repli).
    def from_releases(visitor_types, site_tenant)
      return {} unless site_tenant && release_part?

      part = KioskPublication.part(:journeys, site_tenant)
      return {} unless part

      entries = visitor_types.each_with_object({}) do |type, found|
        entry = part.dig("types", type.public_id) || last_entry(type, site_tenant)
        found[type.id] = entry if entry.is_a?(Hash) && entry["version"].is_a?(String)
      end
      return {} if entries.empty?

      versions = JourneyVersion.frozen_versions.where(public_id: entries.values.map { |entry| entry["version"] })
                               .index_by { |version| [ version.public_id, version.visitor_type_id ] }
      entries.each_with_object({}) do |(type_id, entry), sources|
        version = versions[[ entry["version"], type_id ]]
        next unless version && version.sha256 == entry["sha256"] && Journey.well_formed?(version.document)

        sources[type_id] = Source.new(document: version.document, version: version)
      end
    end

    # Type retiré, absent de la version en cours : une invitation en cours garde le dernier parcours publié sur ce site.
    def last_entry(visitor_type, site_tenant)
      return nil unless visitor_type.retired_at

      KioskRelease.served(site_tenant.site).citing_visitor_type(visitor_type).first&.part(:journeys)&.dig("types", visitor_type.public_id)
    end

    # Le socle de publication (e42afcf5) n'est pas encore dans toutes les branches : on ne s'y branche que s'il existe.
    def release_part?
      Object.const_defined?(:KioskPublication) && KioskPublication.respond_to?(:registered?) && KioskPublication.registered?(:journeys)
    end
  end
end
