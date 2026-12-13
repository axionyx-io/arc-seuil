# frozen_string_literal: true

# Relevé des événements d'audit de la suite (ADM-10, contrôle d'Axionyx du 28/11, 19h48 ; garde : audit_value_guard.rb).
# Actif seulement si SEUIL_AUDIT_VALUES_DIR est posé (étape « Tests : RSpec » de bin/ci) : chaque appel réussi de
# Seuil::Audit.record y est relevé tel qu'il sera stocké (avant/après passés par JSON, acteur par label_for), et le
# processus écrit à la fin <dossier>/<TEST_ENV_NUMBER ou pid>.jsonl. La vérification n'a PAS lieu ici : un passage
# partiel (`bin/rspec spec/models/x_spec.rb`) ne doit jamais échouer pour une valeur qu'il n'a pas vue ; elle est faite
# par `bin/audit-values-check`, étape de bin/ci qui suit la suite complète et fusionne les fichiers.
module AuditValueCollector
  EVENTS = {} # rubocop:disable Style/MutableConstant -- relevé du processus, rempli pendant la suite

  module Hook
    def record(action, **options)
      result = super
      # Appel écrit par une spec (journal fabriqué pour un test : acteur « =HYPERLINK… ») : hors relevé ; seuls les
      # appels du code (app/, lib/) disent ce que le Journal affichera.
      # Aperçu du kiosque (ADM-08) : transaction annulée, rien n'est écrit (spec/requests/kiosk/preview_spec.rb le prouve) ;
      # l'aperçu n'a pas d'acteur et n'atteint jamais le Journal.
      AuditValueCollector.collect(action, options) unless caller_locations(1, 1).first.path.include?("/spec/") || Current.preview?
      result
    end
  end

  module_function

  def dir = ENV["SEUIL_AUDIT_VALUES_DIR"].presence

  def collect(action, options)
    actor = options.key?(:actor) ? options[:actor] : Current.actor
    subject = options[:subject]
    # Acteur passé par son identifiant (« actor: user.login », suspension de la double authentification) : un compte.
    kind = actor.is_a?(String) && User.unscoped.exists?(login: actor) ? "User" : actor&.class&.name
    event = { "action" => action.to_s, "subject_type" => subject&.class&.polymorphic_name,
              "actor_kind" => kind, "actor" => Seuil::Audit.label_for(actor),
              # Contexte de l'écriture : une requête HTTP (Current.request_id) qui écrit sans acteur est un défaut réel ;
              # hors requête (job, service appelé par une spec), « Système » est l'acteur attendu.
              "context" => Current.request_id.present? ? "request" : "other",
              "before" => options[:before] && JSON.parse(JSON.generate(options[:before])),
              "after" => options[:after] && JSON.parse(JSON.generate(options[:after])) }
    EVENTS[JSON.generate(event)] ||= true
  rescue StandardError => e
    # Le relevé ne fait jamais échouer un test ; une erreur est écrite au fichier (et donc vue par la vérification).
    EVENTS[JSON.generate({ "collector_error" => e.class.name, "action" => action.to_s })] ||= true
  end

  def write!
    FileUtils.mkdir_p(dir)
    name = ENV["TEST_ENV_NUMBER"].presence || Process.pid.to_s
    File.write(File.join(dir, "#{name}.jsonl"), EVENTS.keys.map { |line| "#{rendered(line)}\n" }.join)
  end

  # Ce que l'API du Journal et l'export CSV rendent de chaque évènement relevé :
  # « api » = avant/après de la réponse JSON (AuditPublicData), « csv » = texte des colonnes Avant/Après en fr, de, en
  # (AuditDetailsText). La garde y refuse tout entier « *_id » et toute valeur au format DN.
  def rendered(line)
    event = JSON.parse(line)
    return line if event["collector_error"]

    public = AuditPublicData.new(nil)
    api = %w[before after].to_h { |side| [ side, public.call(event[side]) ] }
    csv = AuditDetailsText::MONTHS.keys.flat_map do |locale|
      text = AuditDetailsText.new(locale, zone: Time.zone)
      api.values.map { |data| text.details(data) }
    end
    JSON.generate(event.merge("api" => api, "csv" => csv.compact_blank.uniq))
  rescue StandardError => e
    JSON.generate(JSON.parse(line).merge("render_error" => e.class.name))
  end
end

if AuditValueCollector.dir
  Seuil::Audit.singleton_class.prepend(AuditValueCollector::Hook)
  RSpec.configure { |config| config.after(:suite) { AuditValueCollector.write! } }
end
