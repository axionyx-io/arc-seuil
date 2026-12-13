# frozen_string_literal: true

# V2 point 14 (ADR-0032), reprise sans perte : chaque type de visiteur existant, de toute entité, reçoit une version 1
# figée de son parcours, tirée de son parcours en liste (flow) et de ses règles « sauter l'écran si » (flow_rules) par
# Journey::Legacy : même chemin pour toute réponse (spec/db/migrate_visitor_type_flows_to_journeys_spec.rb).
# Une règle qui ne peut plus s'appliquer (champ supprimé depuis, valeur qu'aucune réponse ne peut prendre :
# Journey::Legacy.usable_rules) n'est pas reprise ; elle ne déclenchait jamais skipped_screens. Seuls des nombres sont
# écrits dans la sortie (aucune clé, aucun nom). Un document que le validateur refuse malgré tout est quand même figé
# (il joue le chemin d'aujourd'hui) et compté « à revoir ».
# Relançable : un type qui a déjà une version figée n'est pas repris. flow et flow_rules restent lus jusqu'à E4 (puis
# retrait, ADR). Jouée par db:migrate (compte admin) ; les triggers n'empêchent pas l'insertion.
# Indépendante des modèles applicatifs (contrôle E3, e3) : lecture et écriture en SQL, constantes recopiées telles
# qu'au 02/12/2026 ; seuls Journey::Legacy et Journey::Validator, qui ne travaillent que sur le JSON, sont appelés.
class MigrateVisitorTypeFlowsToJourneys < ActiveRecord::Migration[8.1]
  # Parcours par défaut et champs standards des types, recopiés tels qu'au 02/12/2026 (DEFAULT_FLOW, STANDARD_KEYS des modèles).
  DEFAULT_FLOW = %w[identity host form policy summary].freeze
  STANDARD_KEYS = %w[first_name last_name company email phone].freeze

  def up
    convert!
  end

  def down
    # Rien : les versions figées sont en ajout seul (trigger) et la table part avec CreateJourneyVersions#down.
  end

  # Rend { types:, versions:, orphan_rules:, to_review: }.
  def convert!
    stats = { types: 0, versions: 0, orphan_rules: 0, to_review: 0 }
    done = connection.select_values("SELECT DISTINCT visitor_type_id FROM journey_versions WHERE frozen_at IS NOT NULL").to_set
    fields = fields_by_type
    now = Time.current
    connection.select_all("SELECT id, tenant_id, flow, flow_rules FROM visitor_types ORDER BY id").each do |row|
      stats[:types] += 1
      next if done.include?(row["id"])

      type_fields = fields.fetch(row["id"], {})
      rules = Array(parse(row["flow_rules"]))
      usable = Journey::Legacy.usable_rules(rules, type_fields)
      document = Journey::Legacy.document_for(Array(parse(row["flow"]) || DEFAULT_FLOW), usable)
      stats[:orphan_rules] += rules.size - usable.size
      stats[:to_review] += 1 unless Journey::Validator.new(document, fields: type_fields).valid?
      insert_version(row, document, now)
      stats[:versions] += 1
    end
    say "parcours repris : #{stats[:versions]} type(s) sur #{stats[:types]}, #{stats[:orphan_rules]} règle(s) orpheline(s) " \
        "abandonnée(s), #{stats[:to_review]} document(s) à revoir"
    stats
  end

  private

  def parse(value) = value.is_a?(String) ? JSON.parse(value) : value

  # Empreinte du JSON canonique (clés triées à tous les niveaux), même calcul que JourneyVersion.digest au 02/12/2026.
  def digest(document) = Digest::SHA256.hexdigest(JSON.generate(canonical(document)))

  def canonical(value)
    case value
    when Hash then value.to_h { |key, item| [ key.to_s, canonical(item) ] }.sort.to_h
    when Array then value.map { |item| canonical(item) }
    else value
    end
  end

  # { visitor_type_id => Validator.fields_for } lu en SQL (indépendant des modèles).
  def fields_by_type
    standard = STANDARD_KEYS
    connection.select_all("SELECT visitor_type_id, `key`, kind, options FROM form_fields").each_with_object({}) do |row, all|
      options = row["kind"] == "list" ? Array(parse(row["options"])).map { |option| option["value"] } : []
      (all[row["visitor_type_id"]] ||= {})[row["key"]] = { "kind" => row["kind"], "options" => options, "standard" => standard.include?(row["key"]) }
    end
  end

  def insert_version(row, document, now)
    values = [ SecureRandom.uuid_v7, row["tenant_id"], row["id"], 1, JSON.generate(document), digest(document), nil, now, now, now ]
    connection.execute <<~SQL.squish
      INSERT INTO journey_versions (public_id, tenant_id, visitor_type_id, number, document, sha256, author_id, frozen_at, created_at, updated_at)
      VALUES (#{values.map { |value| connection.quote(value) }.join(", ")})
    SQL
  end
end
