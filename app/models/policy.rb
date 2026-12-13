# frozen_string_literal: true

# Règlement (interne, sécurité, confidentialité) par langue, avec durée de validité
# de la signature en jours (ADM-07, KIO-05). Une version par ligne : changer le texte crée la version n+1
# (Policy#revise!) et désactive la précédente, que gardent les signatures déjà données. Une seule version
# active par type et par entité. Le règlement de sécurité peut porter un document déposé (PDF, 5 Mo).
# Format du corps (ADR-0030 §5) : `markdown` (versions d'avant la V2, jamais réécrites une fois signées) ou `rt1`
# (SeuilDoc dans body_doc_i18n ; body_i18n en garde le texte brut, pour la recherche et les lecteurs anciens).
class Policy < ApplicationRecord
  # Version remplacée : elle se lit, s'active, mais ne fait jamais naître de version (geste réel du 02/12, M2).
  class Superseded < StandardError
    attr_reader :version, :latest

    def initialize(policy, latest)
      @version = policy.version
      @latest = latest
      super("policy version #{@version} superseded by #{latest}")
    end
  end

  include TenantScoped
  include HasPublicId

  KINDS = %w[internal safety privacy].freeze
  TITLE_MAX = 200
  DOCUMENT_MAX_BYTES = 5.megabytes
  FORMATS = %w[markdown rt1].freeze
  RICH_TEXT_CONTEXT = "policy"

  has_many :signatures, dependent: :restrict_with_error
  has_one_attached :document

  validates :kind, inclusion: { in: KINDS }
  validates :body_format, inclusion: { in: FORMATS }
  validate :documents_valid, if: :rich_text?
  validates :title_i18n, :body_i18n, presence: true
  validates :version, numericality: { greater_than: 0 }, uniqueness: { scope: [ :tenant_id, :kind ] }
  validates :validity_days, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 3650 }
  validate :translations_valid
  # Une version signée ne change plus de contenu (relecture b09) : seule son activation peut évoluer.
  before_update :freeze_signed_content

  scope :active, -> { where(active: true) }
  scope :current, -> { active.order(:kind) }

  # Version courante d'un type (la plus récente active), ou nil.
  def self.current_for(kind)
    active.where(kind: kind.to_s).order(version: :desc).first
  end

  def self.next_version(kind)
    where(kind: kind.to_s).maximum(:version).to_i + 1
  end

  def title(locale = I18n.locale)
    title_i18n[locale.to_s].presence || title_i18n[I18n.default_locale.to_s]
  end

  def body(locale = I18n.locale)
    body_i18n[locale.to_s].presence || body_i18n[I18n.default_locale.to_s].to_s
  end

  def rich_text? = body_format == "rt1"

  # Le corps présenté dans `locale` (repli compris) en SeuilDoc : celui enregistré (rt1), ou la conversion sans perte du
  # Markdown d'une version d'avant la V2 (jamais enregistrée : la version signée reste intacte).
  def rich_document(locale = I18n.locale)
    shown = shown_locale(locale)
    # Version d'avant la V2 : aucune donnée insérable n'existait, « {{…}} » y est du texte (contrôle m1).
    return RichText::MarkdownImporter.from_markdown(body(shown), profile: :long, context: RICH_TEXT_CONTEXT, variables: false) unless rich_text?

    RichText::Document.parse(body_doc_i18n.to_h.fetch(shown), profile: :long, context: RICH_TEXT_CONTEXT)
  end

  # `values` : variables fixes du contexte (tenant.name, site.name) ; l'entité courante par défaut.
  # `kiosk: true` : HTML servi à la TABLETTE (RichText::Translations.kiosk_html, aucun <a>, adresse entre parenthèses ;
  # revue lk-M1 du 08/12). Le lien visiteur, le back-office et le PDF gardent le lien. L'empreinte signée
  # (content_sha256) hache l'arbre du document, pas ce rendu : elle ne change pas.
  def html(locale = I18n.locale, values: nil, kiosk: false)
    values ||= { "tenant.name" => ActsAsTenant.current_tenant&.name }
    return RichText::Translations.kiosk_html(rich_document(locale), values: values) if kiosk

    RichText::Translations.html(rich_document(locale), values: values)
  end

  # Langue du texte réellement présenté pour `locale` (ADM-13) : la sienne si le corps existe et n'est pas vide, sinon la
  # langue de référence. Un document vide vaut une langue absente : jamais un règlement vide présenté ni signé (B1).
  def shown_locale(locale = I18n.locale)
    present = rich_text? ? !self.class.blank_document?(body_doc_i18n.to_h[locale.to_s]) : body_i18n[locale.to_s].present?
    present ? locale.to_s : I18n.default_locale.to_s
  end

  def self.blank_document?(doc)
    doc.blank? || RichText::Document.parse(doc, profile: :long, context: RICH_TEXT_CONTEXT).blank?
  rescue RichText::Document::Invalid
    false # un document invalide n'est pas « vide » : son rendu échoue bruyamment, jamais un repli silencieux
  end

  # Enregistre des corps SeuilDoc ({ "fr" => doc, … }, déjà validés ou non) : format rt1, texte brut tenu à jour.
  # Pour une version signée, passer par revise!(body_doc_i18n: …).
  def assign_documents(docs)
    parsed = docs.to_h.transform_keys(&:to_s).compact_blank.transform_values do |doc|
      RichText::Document.parse(doc, profile: :long, context: RICH_TEXT_CONTEXT)
    end.reject { |_locale, doc| doc.blank? } # langue vidée = absente (B1) ; la référence vide est refusée par documents_valid
    self.body_format = "rt1"
    self.body_doc_i18n = parsed.transform_values(&:to_h)
    self.body_i18n = parsed.transform_values { |doc| RichText::TextRenderer.render(doc) }
    self
  end

  # Contenu soumis à signature : ce que le visiteur lit et accepte, et la durée de son engagement.
  CONTENT = %w[title_i18n body_i18n body_doc_i18n body_format validity_days].freeze

  # Applique une modification. Crée la version suivante (active si celle-ci l'était, la courante étant
  # désactivée) quand le texte change, ou quand le titre, la validité ou le document de sécurité d'une version
  # DÉJÀ SIGNÉE changent : ce qu'un visiteur a signé ne se modifie jamais sur place (relecture b04). Une version
  # jamais signée se corrige sur place. `document_change` signale un document déposé ou retiré. Retourne la
  # version à jour (self ou la nouvelle).
  def revise!(attributes = {}, **options)
    document_change = options.delete(:document_change) || false
    attributes = attributes.to_h.merge(options).stringify_keys
    plain_to_documents!(attributes) if rich_text? && attributes.key?("body_i18n") && !attributes.key?("body_doc_i18n")
    if attributes.key?("body_doc_i18n")
      rich = self.class.new.assign_documents(attributes["body_doc_i18n"])
      if same_body?(rich)
        attributes.delete("body_doc_i18n") # simple réenregistrement : ni nouvelle version, ni nouvelle signature
      else
        attributes.merge!(rich.attributes.slice("body_format", "body_doc_i18n", "body_i18n"))
      end
    end
    attributes = attributes.slice(*CONTENT)
    changed = attributes.select { |key, value| normalize(value) != normalize(self[key]) }
    body_changed = (changed.keys & %w[body_i18n body_doc_i18n body_format]).any?
    return self if changed.empty? && !document_change

    self.class.transaction do
      # Verrou sur les versions du type, LECTURE VERROUILLÉE (voit le dernier état validé, pas l'instantané) : deux
      # écritures simultanées sur la même version ne font naître qu'une version suivante ; la seconde trouve la
      # version remplacée et est refusée (contrôle du code de a9999f5e, majeur 2). Numérotation sans doublon.
      latest = lock_working!

      next tap { update!(changed) } unless body_changed || (frozen_content? && (changed.any? || document_change))

      successor = self.class.create!(self.attributes.slice("kind", *CONTENT, "active")
                                                    .merge(changed).merge("version" => latest[:max] + 1))
      successor.document.attach(document.blob) if document.attached?
      update!(active: false)
      successor
    end
  end

  # Version de travail d'un type : celle EN VIGUEUR, sinon la plus récente (geste réel 20h04, mineur : « remplacée » se
  # juge à l'état, pas au numéro). Toute autre version se lit, ne se modifie pas, ne s'active pas.
  def self.working(kind)
    where(kind: kind).find_by(active: true) || where(kind: kind).order(version: :desc).first
  end

  # Verrou sur les versions du type et LECTURE VERROUILLÉE (dernier état validé, pas l'instantané) ; refuse une version
  # qui n'est pas la version de travail. { max: plus grand numéro }.
  def lock_working!
    rows = self.class.where(kind: kind).lock.pluck(:version, :active)
    working = rows.find { |(_, active)| active }&.first || rows.map(&:first).max
    raise Superseded.new(self, working) unless working == version

    { max: rows.map(&:first).max }
  end

  # Remettre en vigueur une version remplacée (tranché par Axionyx le 02/12 20h04, N5) : on ne la modifie jamais ; une
  # NOUVELLE version naît avec son contenu (titre, texte, validité, document) et entre en vigueur. Les visiteurs la
  # signeront de nouveau. La version de travail, elle, s'active simplement.
  # `working` : public_id de la version de travail que l'écran a vue (c7, double envoi) ; si elle a changé, Stale : un
  # second envoi ne crée pas une seconde version.
  def restore!(working:)
    self.class.transaction do
      rows = self.class.where(kind: kind).lock.pluck(:version, :active, :public_id)
      current = rows.find { |(_, active, _)| active } || rows.max_by(&:first)
      raise Stale unless current[2] == working.to_s

      working = current[0]
      next tap(&:activate!) if working == version

      successor = self.class.create!(attributes.slice("kind", *CONTENT).merge("version" => rows.map(&:first).max + 1, "active" => false))
      successor.document.attach(document.blob) if document.attached?
      successor.activate!
      successor
    end
  end

  def signed?
    signatures.exists?
  end

  # Publiée sur une tablette (part « texts » d'une version non annulée, décision d'Axionyx du 02/12 21h52) : son contenu
  # ne se modifie plus sur place, sinon enregistrer changerait ce que voient les visiteurs sans publier.
  def published?
    return false if public_id.blank?

    KioskRelease.where.not(state: "cancelled")
                .where("JSON_SEARCH(snapshot, 'one', ?, NULL, '$.parts.texts.policies.*.id') IS NOT NULL", public_id).exists?
  end

  # Contenu figé : signé par un visiteur ou publié sur une tablette ; toute modification crée la version suivante.
  def frozen_content?
    signed? || published?
  end

  # Verrou optimiste (revue de e8f3d51d, c3 et c7) : l'écran renvoie la révision qu'il a ouverte ; si la version a changé
  # depuis (autre éditeur, double envoi), refus 409 « modifiée par quelqu'un d'autre ». À appeler sous le verrou du type.
  class Stale < StandardError; end

  def revision
    updated_at&.utc&.iso8601(6)
  end

  def check_revision!(seen)
    return if seen.blank?

    current = self.class.where(id: id).pick(:updated_at)&.utc&.iso8601(6)
    raise Stale unless current == seen.to_s
  end

  # Ancienne voie (API, reprises) : un corps en texte brut ou Markdown envoyé pour une version rt1. Le document reste la
  # seule source de ce que voit le visiteur (contrôle M1) : chaque langue dont le texte change est convertie, les autres
  # gardent leur document ; un texte inchangé ne crée rien.
  def plain_to_documents!(attributes)
    texts = attributes.delete("body_i18n").to_h.transform_keys(&:to_s)
    changed = texts.reject { |locale, text| text.to_s == body_i18n.to_h[locale].to_s }
    return if changed.empty?

    docs = body_doc_i18n.to_h.merge(changed.transform_values do |text|
      RichText::MarkdownImporter.from_markdown(text.to_s, profile: :long, context: RICH_TEXT_CONTEXT).to_h
    end)
    attributes["body_doc_i18n"] = docs
  end

  # Le document reçu dit-il exactement ce que dit déjà cette version (Markdown converti à la lecture compris) ?
  def same_body?(rich)
    locales = (rich.body_doc_i18n.keys | body_doc_i18n.to_h.keys | body_i18n.to_h.compact_blank.keys)
    locales.all? do |locale|
      mine = rich_text? ? body_doc_i18n.to_h[locale] : (body_i18n.to_h[locale].present? ? rich_document(locale).to_h : nil)
      mine == rich.body_doc_i18n[locale]
    end
  end

  # Empreinte du texte présenté au visiteur dans une langue : titre, corps, validité (figée dans Signature).
  # v1 (markdown) : formule d'origine, inchangée pour toujours. v2 (rt1, ADR-0030 §5) : document canonique (empreinte de
  # chaque image comprise) et marqueur de format.
  def content_sha256(locale)
    return Digest::SHA256.hexdigest(JSON.generate([ kind, version, title(locale), body(locale), validity_days ])) unless rich_text?

    Digest::SHA256.hexdigest(JSON.generate([ kind, version, title(locale), rich_document(locale).to_h, validity_days, "rt1" ]))
  end

  # État lisible pour le journal d'audit (avant/après), sans donnée personnelle.
  def audit_state
    { "version" => version, "title" => title_i18n, "validity_days" => validity_days, "active" => active,
      "document" => document.attached? ? document.blob.checksum : nil, "body_format" => body_format,
      "body_sha256" => Digest::SHA256.hexdigest((rich_text? ? body_doc_i18n : body_i18n).to_json) }
  end

  # Active cette version et désactive les autres du même type.
  def activate!
    self.class.transaction do
      self.class.where(kind: kind).where.not(id: id).lock.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
      update!(active: true)
    end
  end

  private

  def freeze_signed_content
    frozen = (changed & (CONTENT + %w[kind version])).any?
    raise ActiveRecord::ReadOnlyRecord, "version signée ou publiée : créer la version suivante (Policy#revise!)" if frozen && frozen_content?
  end

  def normalize(value)
    value.is_a?(Hash) ? value.to_h.stringify_keys.compact_blank : value.to_s
  end

  def documents_valid
    docs = body_doc_i18n
    unless docs.is_a?(Hash) && docs[I18n.default_locale.to_s].present? && (docs.keys.map(&:to_s) - Tenant::SUPPORTED_LOCALES).empty?
      # Langue de référence vide : dit en clair (geste réel du 02/12, mineur), jamais le nom technique du champ.
      errors.add(:base, I18n.t("app.admin.policies.reference_text_missing", locale_name: I18n.default_locale.to_s.upcase))
      return
    end
    docs.each_value { |doc| RichText::Document.parse(doc, profile: :long, context: RICH_TEXT_CONTEXT) }
  rescue RichText::Document::Invalid => e
    errors.add(:body_doc_i18n, :invalid, message: e.errors.join(", "))
  end

  def translations_valid
    body_max = rich_text? ? RichText::Schema.profile(:long).fetch("text_chars") * 2 : SafeMarkdown::MAX_LENGTH
    { title_i18n: TITLE_MAX, body_i18n: body_max }.each do |attribute, max|
      next if attribute == :body_i18n && rich_text? && errors[:base].include?(I18n.t("app.admin.policies.reference_text_missing", locale_name: I18n.default_locale.to_s.upcase))

      value = public_send(attribute)
      unless value.is_a?(Hash) && value[I18n.default_locale.to_s].present? && (value.keys.map(&:to_s) - Tenant::SUPPORTED_LOCALES).empty?
        errors.add(attribute, :invalid)
        next
      end
      errors.add(attribute, :too_long, count: max) if value.values.any? { |v| v.to_s.length > max }
    end
  end
end
