# frozen_string_literal: true

require "json"
require "yaml"
require "active_support/core_ext/string/inflections"

# Garde systémique du Journal (ADM-10, contrôle d'Axionyx du 28/11, 19h48) : le catalogue (lib/seuil/audit_catalog.rb)
# relève les valeurs dans le SOURCE ; il ne voit pas une valeur construite ailleurs (« Règlement : paper », « Format :
# json »). Cette garde juge les valeurs RÉELLEMENT écrites : spec/support/audit_value_collector.rb relève chaque appel de
# Seuil::Audit.record de la suite (action, objet, acteur, avant, après), et `bin/audit-values-check` (étape de bin/ci après
# la suite principale) les passe ici : toute valeur de type code que l'écran Journal afficherait telle quelle, tout nom de
# champ sans libellé, tout acteur absent ou technique sans nom, toute action ou tout objet sans libellé d'export, en FR,
# DE OU EN, est une erreur.
#
# Résolution : portage ligne à ligne de AuditLog.vue (details, detailValue, fieldLabel, actorLabel). Toute évolution de
# ces fonctions se reporte ici (une valeur d'un tableau ou d'un couple from/to est résolue SANS sa clé, comme à l'écran).
module AuditValueGuard
  ROOT = File.expand_path("../..", __dir__)
  LOCALES = %w[fr de en].freeze

  # Règles partagées de l'écran et de l'export (L1) : une seule source.
  RULES = JSON.parse(File.read(File.join(ROOT, "app/frontend/app/audit_rules.json")))
  BOOLEAN_KEYS = RULES.fetch("boolean_keys").freeze
  INTERNAL_KEYS = RULES.fetch("internal_keys").freeze
  PROTOCOLS = RULES.fetch("protocols").keys.freeze
  INTERNAL_ID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
  SERVER_NAMED = %w[role role_id request documents point task].freeze
  HTTP = /\A(?:failed_)?http_\d{3}\z/
  # Nom distinctif LDAP dans un texte de l'export (« cn=Seuil-Hosts,ou=groups,dc=acme,dc=example »).
  DN_IN_TEXT = /\b((?:cn|ou|dc|uid|o)=[^,·]+(?:,\s*(?:cn|ou|dc|uid|o)=[^,·]+)+)/i
  ISO_TIME = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/
  TEMPLATE = /\A[a-z_]+\.[a-z_]+\z/

  # Valeur « de type code » : un mot ASCII sans espace, en minuscules (snake_case, énumération, « fake-simulator »,
  # « api_token:nom ») ou en CamelCase composé (nom de classe). Jamais : un nombre, une date, un UUID, une empreinte
  # hexadécimale, une adresse masquée ou une phrase (espace, majuscule initiale d'un seul mot, accent).
  CODE = /\A(?:[a-z][a-z0-9]*(?:[_\-.:\/][a-z0-9]+)*|[A-Z][a-z0-9]+(?:[A-Z][a-z0-9]+)+)\z/
  HEX_DIGEST = /\A\h{16,}\z/
  # Exclusions par clé, COURTES et justifiées : valeurs qui sont des noms donnés par l'utilisateur ou des identifiants
  # lisibles, jamais une énumération du code.
  FREE_KEYS = {
    "login" => "identifiant de compte saisi (comme l'acteur, un compte garde son identifiant)",
    "host" => "hôte d'un webhook saisi par l'administrateur",
    "client_id" => "identifiant client OIDC saisi (fourni par le fournisseur d'identité)",
    "groups_claim" => "nom de revendication OIDC saisi",
    "saml_groups_attribute" => "nom d'attribut SAML saisi",
    "saml_login_attribute" => "nom d'attribut SAML saisi",
    "file" => "nom du fichier de sauvegarde (bin/backup), à citer tel quel",
    "sha256" => "empreinte d'un fichier",
    "profile" => "profil d'accès réglé dans le système de contrôle d'accès (Exos), nommé par lui",
    "badge_number" => "numéro de badge saisi par l'accueil (texte libre, cité tel quel ; V2-13)",
    "previous_badge_number" => "numéro de badge précédent, saisi par l'accueil (texte libre, cité tel quel ; V2-13)"
  }.freeze
  # Nom d'hôte (« acme.example ») : un domaine saisi, jamais une énumération ; « roles.manage » (pas de point final de
  # domaine connu) reste un code, voir HOSTNAME_KEYS.
  HOSTNAME_KEYS = %w[domain].freeze
  HOSTNAME = /\A[a-z0-9-]+(?:\.[a-z0-9-]+)+\z/

  # Cliquet (ADM-10, contrôle d'Axionyx du 28/11) : manques connus tolérés, [type, motif de clé, motif de valeur] ; une
  # entrée qui ne couvre plus aucun manque fait ÉCHOUER la garde. VIDE (cadre d'Axionyx : la garde trouve, on corrige) ;
  # n'y ajouter une entrée qu'avec l'accord écrit d'Axionyx.
  PENDING = [].freeze

  module_function

  def code?(value)
    value.is_a?(String) && value.match?(CODE) && !value.match?(HEX_DIGEST) && !value.match?(INTERNAL_ID)
  end

  def hidden?(value)
    return value.match?(INTERNAL_ID) if value.is_a?(String)
    return value.any? && value.all? { |item| hidden?(item) } if value.is_a?(Array)

    false
  end

  # Libellés de l'écran (app/frontend/locales) et du serveur (config/locales), par langue.
  def screen(root = ROOT)
    @screen ||= {}
    @screen[root] ||= LOCALES.to_h { |l| [ l, JSON.parse(File.read(File.join(root, "app/frontend/locales/#{l}.json"))) ] }
  end

  def server(root = ROOT)
    @server ||= {}
    @server[root] ||= LOCALES.to_h { |l| [ l, YAML.safe_load_file(File.join(root, "config/locales/#{l}.yml"), aliases: true)[l] ] }
  end

  def reset!
    @screen = @server = nil
  end

  def te?(tree, path)
    node = path.split(".").reduce(tree) { |n, part| n.is_a?(Hash) ? n[part] : nil }
    node.is_a?(String) && !node.empty?
  end

  # Feuilles d'un détail (avant ou après) comme les parcourt l'écran : [:field, clé] pour chaque nom de champ affiché et
  # [:value, clé, valeur] pour chaque valeur scalaire arrivée au bout de detailValue sans traitement particulier.
  def leaves(data, family: nil)
    out = []
    return out unless data.is_a?(Hash)

    data.each do |key, v|
      v = v.reject { |f| data.key?(f.to_s) } if key == "fields" && v.is_a?(Array)
      next if INTERNAL_KEYS.include?(key) || hidden?(v) || (v.is_a?(Array) && v.empty?)

      out << [ :field, key ]
      # Clé d'un champ de formulaire ou d'un type de visiteur : nommée par le serveur (key_labels).
      next if %w[key from].include?(key) && v.is_a?(String) && %w[form_field visitor_type].include?(family)

      value_leaves(v, key, out, family: family, path: [ key ])
    end
    out
  end

  # `key` : clé de résolution (celle du tableau ou du couple from/to, comme à l'écran) ; `shown` : clé citée au rapport.
  def value_leaves(v, key, out, family:, path:, shown: key)
    return if v == true || v == false || v.nil? || v == ""
    return if BOOLEAN_KEYS.include?(key) && [ 0, 1 ].include?(v)
    # Nommés par l'écran ou le serveur : groupe de l'annuaire (nom du DN), type de visiteur (visitor_type_names).
    return if %w[group visitor_type].include?(key) && v.is_a?(String)
    # Clés propres à l'entité nommées par le serveur (App::AuditEventsController#value_names, même source pour l'export).
    return if SERVER_NAMED.include?(key) && (v.is_a?(String) || v.is_a?(Integer))

    case v
    when Array
      return if key == "tenants"
      return v.each { |item| out << [ :field, item.to_s ] } if key == "fields"

      v.reject { |item| hidden?(item) }.each { |item| value_leaves(item, key, out, family: family, path: path, shown: "#{shown}[]") }
    when Hash
      return if v.empty?
      if v.size == 2 && v.key?("from") && v.key?("to")
        value_leaves(v["from"], key, out, family: family, path: path, shown: "#{shown}.from")
        value_leaves(v["to"], key, out, family: family, path: path, shown: "#{shown}.to")
        return
      end
      v.reject { |_, item| hidden?(item) }.each do |k, item|
        # Points de rassemblement d'un rapport d'évacuation : nommés par le serveur (point_labels).
        out << [ :field, k ] unless family == "evacuation" && path.last == "points"
        value_leaves(item, k, out, family: family, path: path + [ k ], shown: "#{shown}.#{k}")
      end
    else
      out << [ :value, key, v, shown ]
    end
  end

  # Langues (fr, de, en) où l'écran AFFICHE la valeur telle quelle, alors qu'elle est un code.
  def raw_value_locales(key, value, root = ROOT)
    # Identifiant séquentiel (« role_id » : 884) affiché tel quel : jamais à l'écran.
    return LOCALES.dup if value.is_a?(Integer) && key.to_s.end_with?("_id")
    return [] unless code?(value) && !FREE_KEYS.key?(key)
    return [] if HOSTNAME_KEYS.include?(key) && value.match?(HOSTNAME)

    v = value.to_s
    LOCALES.reject do |l|
      tree = screen(root)[l]
      (key == "scope" && te?(tree, "app.audit.scope_values.#{v}")) ||
        te?(tree, "app.audit.values.#{key}.#{v}") ||
        (%w[reason error].include?(key) && v.match?(/\A[A-Z][A-Za-z]+\z/) && te?(tree, "app.audit.technical_error")) ||
        (v.match?(HTTP) && te?(tree, "app.audit.http_error")) ||
        v.match?(ISO_TIME) ||
        (v.match?(TEMPLATE) && te?(tree, "app.notifications.templates.#{v.sub('.', '_')}")) ||
        (v.match?(TEMPLATE) && te?(tree, "app.permissions.#{v.tr('.', '_')}")) ||
        (v.match?(TEMPLATE) && te?(tree, "app.webhooks.event_names.#{v.tr('.', '_')}")) ||
        PROTOCOLS.include?(v)
    end
  end

  def raw_field_locales(key, root = ROOT)
    LOCALES.reject { |l| te?(screen(root)[l], "app.audit.fields.#{key}") }
  end

  # Acteur : un compte garde son identifiant ; une borne est « Borne » ; tout autre acteur (technique, jeton, lien) doit
  # être nommé ; un acteur absent est une erreur (l'écran écrit « — »).
  def raw_actor_locales(actor_kind, actor, root = ROOT, action: nil)
    return [] if actor_kind == "User" && actor.to_s != ""
    # Échec de connexion, blocage par débit : l'acteur est l'identifiant SAISI (Sessions, rack_attack), jamais un code ;
    # « unknown » (rien de saisi) reste à nommer.
    return [] if %w[session.login_failed session.locked].include?(action) && actor.to_s != "" && actor != "unknown"
    # Sans acteur : « Système » (Seuil::Audit.label_for écrit « system » ; l'écran nomme aussi l'historique vide).
    return LOCALES.reject { |l| te?(screen(root)[l], "app.audit.actors.system") } if actor.nil? || actor.to_s == ""
    # Identifiant de compte « prénom.nom » passé en texte (requested_by d'une synchronisation) : un compte, jamais un code
    # technique (aucun acteur technique ne contient de point).
    return [] if actor.include?(".") && !actor.include?(":")
    return LOCALES.reject { |l| te?(screen(root)[l], "app.audit.kiosk_actor") } if actor.start_with?("kiosk:")

    LOCALES.reject { |l| te?(screen(root)[l], "app.audit.actors.#{actor}") }
  end

  # Libellés de l'export (CSV : action et objet, config/locales audit_events).
  def raw_export_locales(kind, code, root = ROOT)
    path = kind == :action ? "audit_events.actions.#{code.tr('.', '_')}" : "audit_events.subjects.#{code.underscore.tr('/', '_')}"
    LOCALES.reject { |l| te?(server(root)[l], path) }
  end

  # Tous les manques d'un ensemble d'événements relevés : [type, action, clé, valeur, langues], dédoublonnés.
  def findings(events, root = ROOT)
    found = {}
    add = lambda do |type, action, key, value, locales|
      next if locales.empty?

      found[[ type, key, value ]] ||= { type: type, actions: [], key: key, value: value, locales: locales }
      found[[ type, key, value ]][:actions] |= [ action ]
    end
    events.each do |e|
      action = e["action"]
      family = action.to_s.split(".").first
      add.call("actor", action, "actor", e["actor"], raw_actor_locales(e["actor_kind"], e["actor"], root, action: action))
      # « Système » écrit PENDANT une requête HTTP : l'utilisateur ou la borne qui a agi est perdu (acteur à l'écriture).
      add.call("actor", action, "actor", "system (requête)", LOCALES.dup) if e["context"] == "request" && [ nil, "", "system" ].include?(e["actor"])
      add.call("export_action", action, "action", action, raw_export_locales(:action, action, root))
      add.call("export_subject", action, "subject_type", e["subject_type"], raw_export_locales(:subject, e["subject_type"], root)) if e["subject_type"]
      api_ids(e["api"]).each { |key, value| add.call("api_id", action, key, value, LOCALES.dup) }
      Array(e["csv"]).each { |text| text.scan(DN_IN_TEXT) { |(dn)| add.call("csv_dn", action, "csv", dn, LOCALES.dup) } }
      add.call("render", action, "render_error", e["render_error"], LOCALES.dup) if e["render_error"]
      %w[before after].each do |side|
        leaves(e[side], family: family).each do |kind, key, value, shown|
          if kind == :field
            add.call("field", action, key, nil, raw_field_locales(key, root))
          else
            add.call("value", action, shown, value, raw_value_locales(key, value, root))
          end
        end
      end
    end
    found.values.sort_by { |f| [ f[:type], f[:key].to_s, f[:value].to_s ] }
  end

  # Entiers « *_id » (id séquentiel) dans la réponse de l'API, à tout niveau : [clé, valeur].
  def api_ids(node, out = [])
    case node
    when Hash then node.each { |k, v| k.to_s.end_with?("_id") && v.is_a?(Integer) ? out << [ k, v ] : api_ids(v, out) }
    when Array then node.each { |v| api_ids(v, out) }
    end
    out
  end

  def pending_entry?(entry, finding)
    type, key, value = entry
    finding[:type] == type && finding[:key].to_s.match?(key) && (value.nil? || finding[:value].to_s.match?(value))
  end

  def pending?(finding)
    PENDING.any? { |entry| pending_entry?(entry, finding) }
  end

  def load_events(dir)
    Dir[File.join(dir, "*.jsonl")].flat_map { |file| File.readlines(file).map { |line| JSON.parse(line) } }.uniq
  end
end
