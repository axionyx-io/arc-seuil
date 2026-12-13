# frozen_string_literal: true

require "prism"

# Analyse statique du code atteignable depuis une action de contrôleur (spec/requests/replay_get_exclusions_spec.rb,
# DISP-02) : depuis l'action, les méthodes du contrôleur et de ses ancêtres de app/, et les méthodes des constantes
# appelées (CrossTenant::*, services, modèles, lib/) sont parcourues ; un appel à Seuil::Audit.record, une écriture
# reconnue par son nom ou une méthode « ! » non résolue est un effet. Sont aussi suivis (28/11) :
# - les rappels du contrôleur et de ses ancêtres (before/around/after_action, hérités compris) qui s'appliquent à
#   l'action (only:/except: lus ; une condition if:/unless: inconnue compte comme vraie) ;
# - les appels dynamiques à nom littéral (send(:x), public_send("x"), try(:x), method(:x), &:x), jugés comme l'appel
#   direct ; un appel dynamique à nom calculé (send(nom), &bloc d'une variable non suivie) est un effet : rouge tant
#   qu'il n'est pas écrit en clair ou que la route n'est pas exclue.
# Les méthodes d'un objet de classe inconnue (variable locale, association) restent jugées sur leur nom : l'appel réel
# de la spec, deux fois par route et avec le compte des lignes de chaque table, prouve qu'elles n'écrivent pas.
module ReplayStaticScan
  ROOTS = %w[app lib config].map { |dir| "#{Rails.root.join(dir)}/" }.freeze
  # Écritures reconnues par leur nom, quel que soit le receveur (variable locale, association…).
  WRITES = %i[
    update update! update_all update_column update_columns save save! create create! find_or_create_by find_or_create_by!
    create_or_find_by create_or_find_by! destroy destroy! destroy_all delete_all touch touch_all increment! decrement!
    toggle! insert insert! insert_all insert_all! upsert upsert_all perform_later perform_now deliver_later deliver_now
    deliver broadcast broadcast_to attach purge purge_later
  ].freeze
  # Méthodes « ! » qui ne font que lire, lever une erreur, verrouiller une ligne lue ou modifier un objet en mémoire.
  SAFE_BANGS = %i[
    find! find_by! find_sole_by! sole! take! first! last! second! verify! expect! parse! authorize! lock! instruct!
    merge! reverse_merge! deep_merge! compact! map! sort! sort_by! uniq! gsub! sub! strip! squish! reject! select! flatten!
    reverse! shuffle! transform_values! transform_keys! deep_stringify_keys! deep_symbolize_keys! slice! except!
  ].freeze
  # Receveurs dont les « écritures » restent dans la réponse HTTP ou en mémoire (en-têtes, cookies, document PDF…).
  LOCAL_RECEIVERS = %w[cookies flash headers response response.headers params request pdf.font_families].freeze
  # Appels dont le nom de la méthode appelée est le premier argument.
  DYNAMIC = %i[send public_send __send__ try try!].freeze
  # Écritures techniques, sans conséquence au second envoi (aussi admises par l'appel réel de la spec).
  TECHNICAL = {
    touch_seen!: "dernière vue d'une tablette (kiosks.last_seen_at, au plus toutes les 30 s)",
    touch_used!: "dernier usage d'un jeton d'API (api_tokens.last_used_at)"
  }.freeze
  # Méthodes RELUES, non parcourues : leur effet ne se répète pas au second envoi d'une lecture, ou n'est pas atteint par
  # une lecture. Chaque entrée doit être rencontrée (spec : aucune entrée périmée) ; la changer demande une relecture.
  REVIEWED_METHODS = {
    "App::BaseController#select_tenant!" =>
      "entité choisie une fois par session (session.tenant_selected) : au second envoi, require_tenant! la trouve choisie",
    "KioskApp::BaseController#journal_remote_rejection" =>
      "refus d'une session de téléphone : audit au plus une fois par minute et par session (REJECTION_AUDIT_EVERY)",
    "KioskApp::BaseController#claim_remote_session" =>
      "consommation d'une session de téléphone : actions remote_consuming seulement, jamais une lecture GET (prouvé par la spec)",
    "KioskApp::BaseController#reject_preview" =>
      "refus d'un jeton d'aperçu (kiosk.preview_rejected) : chaque requête refusée est une tentative réelle, journalisée " \
      "comme telle ; aucune donnée ni état changé (décision à confirmer par Axionyx)",
    "KioskRemoteSession.authenticate!" => "lecture de la session de téléphone ; check! ne fait que lever Rejected"
  }.freeze
  # Appels dynamiques à nom calculé, relus : le nom vient d'une liste fermée de pièces jointes (lecture seule).
  REVIEWED_DYNAMIC = {
    "site_tenant.public_send(kind.to_s)" => "pièce jointe du thème, kind ∈ SiteTenant::THEME_ASSETS (ThemeAssetSending)",
    "site.public_send(kind)" => "plan d'accès ou de parking, kind ∈ Site::PLANS (App::Admin::SitesController#plan)",
    "site.public_send(p)" => "plans du site, p ∈ Site::PLANS (fiche JSON du site)"
  }.freeze

  # Entrées relues rencontrées depuis le dernier reset_reviewed! (la spec vérifie qu'aucune n'est périmée).
  def self.reviewed = @reviewed.to_a
  def self.reset_reviewed! = (@reviewed = Set.new)

  module_function

  def program(file)
    (@programs ||= {})[file] ||= Prism.parse_file(file).value
  end

  def def_node(file, line)
    (@defs ||= {})[[ file, line ]] ||= begin
      found = nil
      stack = [ program(file) ]
      while (node = stack.pop)
        (found = node) && break if node.is_a?(Prism::DefNode) && node.location.start_line == line
        stack.concat(node.compact_child_nodes)
      end
      found
    end
  end

  def ours?(method)
    file = method&.source_location&.first
    file && (@roots || ROOTS).any? { |root| file.start_with?(root) } && !file.end_with?("lib/seuil/audit.rb")
  end

  # Rappels de l'action (méthodes nommées) : chaîne complète du contrôleur, ancêtres compris ; only:/except: appliqués.
  # Un rappel qui n'est pas une méthode nommée (bloc, objet) est rendu tel quel : jugé non suivi.
  def callbacks(klass, action)
    klass._process_action_callbacks.select { |cb| applies?(cb, action.to_s) }.map(&:filter)
  end

  def applies?(callback, action)
    conditions = ->(ivar) { Array(callback.instance_variable_get(ivar)) }
    filter_match = ->(c) { c.is_a?(AbstractController::Callbacks::ActionFilter) ? c.instance_variable_get(:@actions).include?(action) : nil }
    conditions.call(:@if).all? { |c| filter_match.call(c) != false } &&
      conditions.call(:@unless).none? { |c| filter_match.call(c) == true }
  end

  def resolve_const(name, nesting)
    parts = nesting.to_s.split("::")
    (parts.size.downto(0)).each do |i|
      candidate = (parts.first(i) + [ name ]).join("::")
      return Object.const_get(candidate) if Object.const_defined?(candidate)
    rescue NameError
      next
    end
    nil
  end

  # Signaux d'effet du code atteignable depuis klass#action : [ « fichier:ligne effet » ].
  def effects(klass, action, roots: ROOTS)
    @roots = roots
    @seen = {}
    @reviewed ||= Set.new
    signals = []
    context = { kind: :instance, klass: klass }
    callbacks(klass, action).each do |filter|
      case filter
      when Symbol
        walk(klass.instance_method(filter), context, signals) if klass.method_defined?(filter) || klass.private_method_defined?(filter)
      when Proc then walk_proc(filter, context, signals)
      else signals << "#{klass.name} rappel non suivi #{filter.class}"
      end
    end
    walk(klass.instance_method(action), context, signals)
    signals.uniq
  ensure
    @roots = nil
  end

  def walk(method, context, signals)
    return unless ours?(method)

    file, line = method.source_location
    key = [ file, line, context[:klass] || context[:object] ]
    return if @seen[key]

    @seen[key] = true
    label = method_label(method)
    return @reviewed << label if REVIEWED_METHODS.key?(label)

    node = def_node(file, line) or return
    walk_body(node.body, file, method, context, signals)
  end

  # « Classe#méthode » (instance) ou « Classe.méthode » (singleton).
  def method_label(method)
    owner = method.owner
    owner.singleton_class? ? "#{owner.attached_object.name}.#{method.name}" : "#{owner.name}##{method.name}"
  end

  # Rappel écrit en bloc (before_action -> { … }, before_action { … }) : son corps est parcouru comme une méthode.
  def walk_proc(proc, context, signals)
    file, line = proc.source_location
    return unless file && (@roots || ROOTS).any? { |root| file.start_with?(root) }

    stack = [ program(file) ]
    while (node = stack.pop)
      if (node.is_a?(Prism::LambdaNode) || node.is_a?(Prism::BlockNode)) && node.location.start_line == line
        return walk_body(node.body, file, nil, context, signals)
      end

      stack.concat(node.compact_child_nodes)
    end
    signals << "#{file.delete_prefix("#{Rails.root}/")}:#{line} rappel en bloc introuvable"
  end

  def walk_body(body, file, method, context, signals)
    nesting = context[:klass] || context[:object]
    stack = [ body ].compact
    while (child = stack.pop)
      stack.concat(child.compact_child_nodes)
      case child
      when Prism::SuperNode, Prism::ForwardingSuperNode
        walk(method.super_method, context, signals) if method.is_a?(UnboundMethod) && method.super_method
      when Prism::CallNode
        inspect_call(child, file, nesting, context, signals)
      end
    end
  end

  def inspect_call(call, file, nesting, context, signals)
    name = call.name
    return unless name.match?(/\A[a-z_]/) # opérateurs (!, ==, []…)

    where = "#{file.delete_prefix("#{Rails.root}/")}:#{call.location.start_line}"
    block_symbol(call, where, signals)
    return dynamic_call(call, where, nesting, context, signals) if (DYNAMIC.include?(name) || name == :method) && call.arguments

    judge(call, name, where, nesting, context, signals)
  end

  # Nom littéral d'un appel dynamique (:x, "x"), ou nil s'il est calculé.
  def literal_name(node)
    node.unescaped.to_sym if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
  end

  # send(:x, …), public_send("x"), try(:x), method(:x) : jugé comme l'appel x sur le même receveur.
  def dynamic_call(call, where, nesting, context, signals)
    target_name = literal_name(call.arguments&.arguments&.first)
    return @reviewed << call.slice if REVIEWED_DYNAMIC.key?(call.slice)
    return signals << "#{where} appel dynamique #{call.slice} (nom calculé, non suivi)" unless target_name

    judge(call, target_name, where, nesting, context, signals)
  end

  # &:x (méthode appelée sur chaque élément, classe inconnue) : jugé sur son nom ; &bloc d'une variable : non suivi.
  def block_symbol(call, where, signals)
    block = call.block
    return unless block.is_a?(Prism::BlockArgumentNode) && block.expression

    sym = literal_name(block.expression)
    return if block.expression.is_a?(Prism::CallNode) && block.expression.name == :method # &method(:x) : suivi par dynamic_call
    return signals << "#{where} &#{block.expression.slice} (bloc non suivi)" unless sym || block.expression.is_a?(Prism::LocalVariableReadNode)

    signals << "#{where} &:#{sym}" if sym && write_name?(sym)
  end

  def write_name?(name)
    WRITES.include?(name) || (name.end_with?("!") && !SAFE_BANGS.include?(name) && !name.match?(/\Afind_by_\w+!\z/))
  end

  def judge(call, name, where, nesting, context, signals)
    receiver_text = call.receiver&.slice.to_s
    return signals << "#{where} Seuil::Audit.record" if name == :record && receiver_text.end_with?("Audit")
    # Donnée de la session du navigateur consommée (demande de connexion unique en cours…) : un second envoi la trouve vide.
    return signals << "#{where} session.delete" if name == :delete && receiver_text == "session"

    target = resolve_call(call, nesting, context, name)
    return walk(target[0], target[1], signals) if target && ours?(target[0])
    return if LOCAL_RECEIVERS.include?(receiver_text)

    return @reviewed << name.to_s if TECHNICAL.key?(name)

    if WRITES.include?(name)
      signals << "#{where} #{name}"
    elsif name.end_with?("!") && !SAFE_BANGS.include?(name) && !name.match?(/\Afind_by_\w+!\z/)
      signals << "#{where} #{name}#{' (non résolue)' unless target}"
    end
  end

  def const_named(node, nesting)
    return unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

    resolve_const(node.slice.delete_prefix("::"), nesting.is_a?(Module) ? nesting.name : nil)
  end

  # Classe construite par une méthode sans argument qui rend « Constante.new(...) » (souvent mémorisée : @x ||= …).
  def built_class(method, nesting)
    file, line = method.source_location
    node = ours?(method) && def_node(file, line)
    return unless node&.body

    stack = [ node.body ]
    while (child = stack.pop)
      return const_named(child.receiver, nesting) if child.is_a?(Prism::CallNode) && child.name == :new && const_named(child.receiver, nesting)

      stack.concat(child.compact_child_nodes)
    end
    nil
  end

  def instance_target(klass, name)
    return unless klass.is_a?(Class) && (klass.method_defined?(name) || klass.private_method_defined?(name))

    [ klass.instance_method(name), { kind: :instance, klass: klass } ]
  end

  # Méthode appelée quand le receveur est connu : soi-même, une constante, Constante.new(...), ou une méthode de soi qui
  # construit l'objet (oidc_login.finish → Authentication::OidcLogin#finish).
  def resolve_call(call, nesting, context, name = call.name)
    receiver = call.receiver
    case receiver
    when nil, Prism::SelfNode
      if context[:kind] == :instance
        klass = context[:klass]
        return [ klass.instance_method(name), context ] if klass.method_defined?(name) || klass.private_method_defined?(name)
      elsif context[:object].respond_to?(name, true)
        return [ context[:object].method(name), context ]
      end
    when Prism::ConstantReadNode, Prism::ConstantPathNode
      const = const_named(receiver, nesting)
      return [ const.method(name), { kind: :singleton, object: const } ] if const.is_a?(Module) && const.respond_to?(name, true)
    when Prism::CallNode
      return instance_target(const_named(receiver.receiver, nesting), name) if receiver.name == :new
      return unless receiver.receiver.nil? && receiver.arguments.nil?

      builder = resolve_call(receiver, nesting, context)
      klass = builder && built_class(builder[0], nesting)
      return instance_target(klass, name) if klass
    end
    nil
  rescue NameError
    nil
  end
end
