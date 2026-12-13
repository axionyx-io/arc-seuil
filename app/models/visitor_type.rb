# frozen_string_literal: true

# Type de visiteur (visiteur, intervenant, groupe, livreur, candidat…) avec son parcours au kiosque
# (ADM-04) : `flow` liste les écrans dans l'ordre, après l'accueil et le choix de l'entité.
class VisitorType < ApplicationRecord
  include TenantScoped
  include HasPublicId

  # Écrans du parcours. « photo » (KIO-11, lot 4) est accepté pour ne pas rouvrir le modèle plus tard ; « tasks »
  # (VIS-11) présente la liste de tâches de l'intervenant après le règlement ; « safety » (KIO-12) les consignes de
  # sécurité du type, texte ou vidéo courte.
  SCREENS = %w[identity host form policy tasks safety photo summary].freeze
  DEFAULT_FLOW = %w[identity host form policy summary].freeze

  # Types installés pour toute nouvelle entité (ADM-04) ; l'administrateur les ajuste ensuite.
  DEFAULTS = {
    "visitor" => { name: { "fr" => "Visiteur", "de" => "Besucher", "en" => "Visitor" }, flow: DEFAULT_FLOW },
    "contractor" => { name: { "fr" => "Intervenant", "de" => "Handwerker", "en" => "Contractor" },
                      flow: %w[identity host form policy tasks summary], access_profile: "contractor", send_safety_docs: true,
                      task_templates: [
                        { "label_i18n" => { "fr" => "J'ai pris connaissance des consignes de sécurité du site",
                                            "de" => "Ich habe die Sicherheitsanweisungen des Standorts zur Kenntnis genommen",
                                            "en" => "I have read the site safety instructions" },
                          "kind" => "checklist", "required" => true },
                        { "label_i18n" => { "fr" => "Je porte les équipements de protection requis (casque, chaussures de sécurité)",
                                            "de" => "Ich trage die vorgeschriebene Schutzausrüstung (Helm, Sicherheitsschuhe)",
                                            "en" => "I am wearing the required protective equipment (helmet, safety shoes)" },
                          "kind" => "ppe", "required" => true }
                      ] },
    "group" => { name: { "fr" => "Groupe", "de" => "Gruppe", "en" => "Group" }, flow: %w[identity host form summary],
                 send_wifi: false, send_policy: false, group_visit: true },
    "delivery" => { name: { "fr" => "Livreur", "de" => "Lieferant", "en" => "Delivery" }, flow: %w[identity host summary],
                    send_wifi: false, send_policy: false },
    "candidate" => { name: { "fr" => "Candidat·e", "de" => "Bewerber/in", "en" => "Candidate" }, flow: DEFAULT_FLOW }
  }.freeze

  has_many :form_fields, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :visitor_type
  has_many :visits, dependent: :restrict_with_error
  # Parcours en graphe versionné (V2 point 14, ADR-0032) : versions figées gardées après la suppression du type (preuve,
  # ajout seul) ; le brouillon part avec lui. Déclaré après :visits : un type qui a des visites n'est pas supprimé.
  has_many :journey_versions, dependent: nil, inverse_of: :visitor_type
  has_one :journey_draft, -> { drafts }, class_name: "JourneyVersion", dependent: :destroy, inverse_of: false
  # Un type nouveau reçoit son brouillon de parcours. Ensuite, le parcours ne s'écrit que dans l'onglet Parcours du Studio
  # (V2-14, E6) : un changement de flow ou flow_rules (seeds, specs, modèle ADM-15) ne touche jamais le brouillon ; un
  # modèle copié ou appliqué emporte explicitement le brouillon du modèle (VisitorTypeTemplate).
  after_create -> { JourneyVersion.sync_legacy_draft!(self) }

  attribute :flow, :json, default: -> { DEFAULT_FLOW.dup }
  # Règles conditionnelles du parcours (ADM-14) : [{ "skip" => écran, "field" => clé, "equals" => valeur }] ; l'écran
  # est sauté quand la réponse au champ vaut la valeur. Le champ est un champ personnalisé « liste » ou « oui/non » de
  # l'écran « form » ; seul un écran placé APRÈS le formulaire se saute, jamais l'identité, l'hôte ni le récapitulatif.
  # Le kiosque les applique (lib/flowRules.ts) et le serveur les rejoue à l'arrivée : un client qui saute un écran que
  # les réponses n'autorisent pas à sauter est refusé (règlement non signé, tâches non confirmées).
  attribute :flow_rules, :json, default: -> { [] }
  RULE_SCREENS = %w[policy tasks safety photo].freeze
  # Consignes de sécurité (KIO-12) : texte par langue et vidéo MP4 courte, à chaque visite ou à la première seulement.
  SAFETY_FREQUENCIES = %w[every first].freeze
  SAFETY_TEXT_MAX = 2000
  SAFETY_VIDEO_MAX_BYTES = 30.megabytes
  # Vidéo jamais purgée d'office (V2 point 18, recontrôle de 33b55792) : remplacée, retirée ou à la destruction du type,
  # elle est seulement détachée et reste servie tant qu'une publication la cite ; seule SafetyVideoSweepJob (chaque nuit,
  # sous le verrou de publish!) supprime une vidéo que plus aucune version ne cite.
  has_one_attached :safety_video, dependent: false
  # Questionnaire de pré-visite (VIS-13) : les champs personnalisés du type, demandés par lien avant la visite ; et
  # documents à déposer : [{ "key" => "assurance", "label_i18n" => {…}, "required" => bool }], 10 au plus.
  attribute :document_requests, :json, default: -> { [] }
  DOCUMENT_REQUESTS_MAX = 10
  RULES_MAX = 20
  # Liste de tâches de l'intervenant (VIS-11) : [{ "label_i18n" => {…}, "kind" => "checklist" | "ppe", "required" => bool }].
  attribute :task_templates, :json, default: -> { [] }
  TASKS_MAX = 20
  # Modèle d'étiquette (REC-10) : champs imprimés, dans l'ordre ; nil = mise en page standard. Le QR de sortie est
  # toujours imprimé (il n'est pas un champ) ; « photo » n'imprime que la photo consentie du passage (KIO-11) ;
  # « logo » celui du thème du site (PNG ou JPEG ; un SVG n'est pas imprimé). L'impression elle-même suit print_label.
  LABEL_FIELDS = %w[logo tenant name company host date visitor_type photo].freeze
  DEFAULT_LABEL_FIELDS = %w[tenant name company host date].freeze

  validates :key, presence: true, format: { with: /\A[a-z][a-z0-9_]{1,63}\z/ }, uniqueness: { scope: :tenant_id, conditions: -> { active } }, unless: :retired_at
  validates :name_i18n, presence: true
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  # Profil d'accès Exos du type (REC-05, Q-L2-14) : identifiant court, vide = pas de badge automatique.
  validates :access_profile, length: { maximum: 64 }, format: { with: /\A[\w.:-]*\z/ }, allow_blank: true
  normalizes :access_profile, with: ->(value) { value.to_s.strip.presence }
  validate :name_translated
  validate :flow_valid
  validate :label_fields_valid
  validate :flow_rules_valid
  validates :safety_frequency, inclusion: { in: SAFETY_FREQUENCIES }
  validate :safety_text_valid
  validate :document_requests_valid
  before_validation :cast_rule_values
  validate :task_templates_valid

  scope :ordered, -> { order(:position, :key) }
  # Supprimer un type le RETIRE (V2-14, décision Axionyx 03/12 06h36) : la tablette le sert jusqu'à « Publier ».
  scope :active, -> { where(retired_at: nil) }

  PARTICIPANTS_MAX = 500

  # Installe les types et leurs champs standard pour l'entité courante (idempotent).
  def self.install_defaults!
    DEFAULTS.each_with_index.map do |(key, attrs), index|
      type = active.find_or_initialize_by(key: key)
      if type.new_record?
        type.assign_attributes(name_i18n: attrs[:name], flow: attrs[:flow], position: index,
                               send_wifi: attrs.fetch(:send_wifi, true), send_policy: attrs.fetch(:send_policy, true),
                               group_visit: attrs.fetch(:group_visit, false), send_safety_docs: attrs.fetch(:send_safety_docs, false),
                               access_profile: attrs[:access_profile], task_templates: attrs.fetch(:task_templates, []))
        type.save!
      end
      type.install_standard_fields!
      type
    end
  end

  # Efface les types retirés que plus rien ne cite ; rend leur nombre (purge nocturne, RetentionPurge).
  def self.purge_retired!
    where.not(retired_at: nil).find_each.count { |type| type.purge_if_unused! }
  end

  # Sans validation : un type dont d'anciens réglages ne seraient plus valables doit pouvoir être retiré.
  def retire!
    self.retired_at = Time.current
    save!(validate: false)
  end

  def purge_if_unused!
    return false if retired_at.nil? || cited?

    destroy!
    true
  end

  # Publication (même remplacée : le retour arrière peut la reprendre), visite ou invitation, statistique.
  def cited?
    KioskRelease.citing_visitor_type(self).exists? || visits.exists? ||
      [ DailyStat, ContractorStat ].any? { |stat| stat.exists?(visitor_type_id: id) }
  end

  def name(locale = I18n.locale)
    name_i18n[locale.to_s].presence || name_i18n[I18n.default_locale.to_s] || key
  end

  # Documents joints à l'invitation selon le type (VIS-04) : règlements actifs présentés sur le site si send_policy,
  # documentation sécurité (pièce du règlement « safety ») si send_safety_docs ; rien pour un groupe.
  # V2 point 18 (revue de b039526e, T-M1) : versions PUBLIÉES, celles que le visiteur signera à la borne.
  def invitation_documents(site_tenant)
    published = TextsPart.policies(site_tenant)
    current = published.order(:kind, version: :desc).group_by(&:kind).transform_values(&:first)
    policies = send_policy ? current.values_at(*TextsPart.policy_kinds(site_tenant)).compact.sort_by(&:kind) : []
    safety = send_safety_docs ? current["safety"] : nil
    { policies: policies, safety_document: safety&.document&.attached? ? safety.document : nil }
  end

  def label_layout
    label_fields.presence || DEFAULT_LABEL_FIELDS
  end

  # Parcours en liste (écran actuel du type) : référence de l'équivalence pour les specs et la reprise. L'application ne
  # l'interroge plus : elle rejoue le chemin servi (Journey::Replay, E4).
  def screen?(screen)
    flow.include?(screen.to_s)
  end

  def safety_text(locale = I18n.locale)
    texts = safety_text_i18n.is_a?(Hash) ? safety_text_i18n : {}
    texts[locale.to_s].presence || texts[I18n.default_locale.to_s].presence
  end

  # Consignes en contenu riche (V2 point 15) : profil long, données de l'entité et du site seulement.
  SAFETY_RICH = { profile: :long, context: "safety" }.freeze

  # Documents par langue (enregistrés, sinon texte d'origine converti à la lecture, sans réécriture).
  def safety_documents = RichText::Translations.documents(safety_doc_i18n, safety_text_i18n, **SAFETY_RICH)

  # Documents soumis par l'éditeur : document par langue, texte brut tenu à jour dans safety_text_i18n.
  def assign_safety_documents(input)
    docs, texts = RichText::Translations.assign(input, **SAFETY_RICH, values: { "tenant.name" => ActsAsTenant.current_tenant&.name })
    self.safety_doc_i18n = docs.presence
    self.safety_text_i18n = texts
    self
  end

  # Le lien de questionnaire part-il avec l'invitation ? (questionnaire activé, ou documents demandés)
  def pre_visit?
    questionnaire || Array(document_requests).any?
  end

  def document_label(request, locale = I18n.locale)
    labels = request["label_i18n"].to_h
    labels[locale.to_s].presence || labels[I18n.default_locale.to_s].presence || labels.values.find(&:present?) || request["key"]
  end

  # Le champ sert-il à une règle du parcours ? (il ne se supprime pas tant que la règle existe)
  def rule_field?(key)
    Array(flow_rules).any? { |rule| rule["field"] == key.to_s }
  end

  # Champs standard (identité) avec leur exigence par défaut ; les champs personnalisés s'y ajoutent.
  def install_standard_fields!
    FormField::STANDARD.each_with_index do |(key, defaults), index|
      form_fields.find_or_create_by!(key: key) do |field|
        field.assign_attributes(defaults.merge(position: index))
      end
    end
  end

  private

  def name_translated
    return if name_i18n.is_a?(Hash) && name_i18n[I18n.default_locale.to_s].present? &&
              (name_i18n.keys.map(&:to_s) - Tenant::SUPPORTED_LOCALES).empty?

    errors.add(:name_i18n, :invalid)
  end

  # Parcours valide : écrans connus, sans doublon, l'identité en tête, l'hôte présent (toute visite a un hôte,
  # prévenu à l'arrivée : NOT-01) et le récapitulatif à la fin.
  def label_fields_valid
    return if label_fields.nil?
    return if label_fields.is_a?(Array) && label_fields.any? && label_fields.uniq == label_fields && (label_fields - LABEL_FIELDS).empty?

    errors.add(:label_fields, :invalid)
  end

  def flow_valid
    screens = flow
    valid = screens.is_a?(Array) && screens.all? { |s| SCREENS.include?(s) } && screens.uniq.size == screens.size &&
            screens.first == "identity" && screens.include?("host") && screens.last == "summary"
    errors.add(:flow, :invalid) unless valid
  end

  def document_requests_valid
    list = document_requests.nil? ? [] : document_requests
    valid = list.is_a?(Array) && list.size <= DOCUMENT_REQUESTS_MAX && list.map { |r| r.is_a?(Hash) && r["key"] }.uniq.size == list.size &&
            list.all? do |request|
              request.is_a?(Hash) && request.keys.sort == %w[key label_i18n required] && request["key"].to_s.match?(/\A[a-z][a-z0-9_]{1,63}\z/) &&
                [ true, false ].include?(request["required"]) && request["label_i18n"].is_a?(Hash) &&
                (request["label_i18n"].keys - Tenant::SUPPORTED_LOCALES).empty? && request["label_i18n"].values.any?(&:present?) &&
                request["label_i18n"].values.all? { |label| label.is_a?(String) && label.length <= 120 }
            end
    errors.add(:document_requests, :invalid) unless valid
  end

  def safety_text_valid
    return safety_documents_valid if safety_doc_i18n.present?

    texts = safety_text_i18n
    return if texts.nil?
    return if texts.is_a?(Hash) && (texts.keys.map(&:to_s) - Tenant::SUPPORTED_LOCALES).empty? &&
              texts.values.all? { |value| value.is_a?(String) && value.length <= SAFETY_TEXT_MAX }

    errors.add(:safety_text_i18n, :invalid)
  end

  # Texte riche : limites du profil long (RichText::Schema), pas celles du texte d'avant.
  def safety_documents_valid
    docs = safety_doc_i18n
    return errors.add(:safety_doc_i18n, :invalid) unless docs.is_a?(Hash) && (docs.keys.map(&:to_s) - Tenant::SUPPORTED_LOCALES).empty?

    docs.each_value { |doc| RichText::Document.parse(doc, **SAFETY_RICH) }
  rescue RichText::Document::Invalid => e
    errors.add(:safety_doc_i18n, :invalid, message: e.errors.join(", "))
  end

  # Oui/non reçu d'un formulaire (« true », « false ») : typé comme les réponses du kiosque (FormAnswers).
  def cast_rule_values
    self.flow_rules = [] if flow_rules.nil? # types créés avant ADM-14
    return unless flow_rules.is_a?(Array)

    kinds = form_fields.to_h { |field| [ field.key, field.kind ] }
    self.flow_rules = flow_rules.map do |rule|
      next rule unless rule.is_a?(Hash) && kinds[rule["field"]] == "boolean"

      value = rule["equals"]
      value = true if FormAnswers::TRUE_VALUES.include?(value)
      value = false if FormAnswers::FALSE_VALUES.include?(value)
      rule.merge("equals" => value)
    end
  end

  def flow_rules_valid
    rules = flow_rules
    return errors.add(:flow_rules, :invalid) unless rules.is_a?(Array) && rules.size <= RULES_MAX && flow.is_a?(Array)

    fields = form_fields.reject(&:standard?).index_by(&:key)
    form_at = flow.index("form")
    valid = rules.all? do |rule|
      next false unless rule.is_a?(Hash) && rule.keys.sort == %w[equals field skip]

      field = fields[rule["field"]]
      skip_at = flow.index(rule["skip"])
      field && RULE_SCREENS.include?(rule["skip"]) && form_at && skip_at && skip_at > form_at &&
        (field.kind == "boolean" ? [ true, false ].include?(rule["equals"]) : field.kind == "list" && field.option_values.include?(rule["equals"]))
    end
    errors.add(:flow_rules, :invalid) unless valid && rules.uniq.size == rules.size
  end

  # Chaque tâche : un libellé dans au moins une langue (200 caractères au plus), un type, obligatoire ou non.
  def task_templates_valid
    list = task_templates
    valid = list.is_a?(Array) && list.size <= TASKS_MAX && list.all? do |task|
      task.is_a?(Hash) && task.keys.sort == %w[kind label_i18n required] && Task::KINDS.include?(task["kind"]) &&
        [ true, false ].include?(task["required"]) && task["label_i18n"].is_a?(Hash) &&
        (task["label_i18n"].keys - Tenant::SUPPORTED_LOCALES).empty? && task["label_i18n"].values.any?(&:present?) &&
        task["label_i18n"].values.all? { |label| label.is_a?(String) && label.length <= 200 }
    end
    errors.add(:task_templates, :invalid) unless valid
  end
end
