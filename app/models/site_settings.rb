# frozen_string_literal: true

# Réglages d'une entité sur un site (colonne JSON site_tenants.settings, ADM-03) : objet de valeur typé,
# validé avant écriture. Seules les clés connues sont lues et réécrites ; les lots suivants ajoutent les
# leurs (thème ADM-06, règlements ADM-07) ici, jamais directement dans le JSON.
class SiteSettings
  include ActiveModel::Model
  include ActiveModel::Attributes

  HOSTS_MODES = %w[all list].freeze
  # Textes du site par langue : lieu d'attente et consignes (ADM-03), accueil et fin de parcours (ADM-06).
  # badge_instructions : consigne de badge, au récapitulatif de la borne seulement si l'arrivée
  # porte un badge émis ou prévu (BadgeLifecycle.expected?) ; instructions : consignes affichées à tous.
  TEXT_KEYS = %w[waiting_area instructions badge_instructions welcome farewell].freeze
  COLOR_KEYS = %w[primary accent].freeze
  # Les couleurs servent de fond à un texte blanc (boutons, bandeau) : contraste AA exigé (§7.5).
  TEXT_MAX = 500
  HOSTS_MAX = 500
  LOGIN_FORMAT = /\A[a-z0-9._@-]{1,120}\z/

  attribute :default_site, :boolean, default: false
  attribute :hosts_mode, :string, default: "all"
  attribute :host_logins, default: -> { [] }
  attribute :texts, default: -> { {} }
  # Textes du site en contenu riche (V2 point 15) : { clé => { langue => SeuilDoc } }, à côté de `texts` (texte brut tenu à
  # jour : recherche, retour arrière, anciens lecteurs). Une clé sans document se lit depuis `texts`, convertie à la
  # lecture (RichText::Translations), jamais réécrite.
  attribute :texts_doc, default: -> { {} }
  attribute :colors, default: -> { {} }
  # Types de règlement présentés au kiosque sur ce site (ADM-03/ADM-07) : tous par défaut.
  attribute :policy_kinds, default: -> { Policy::KINDS.dup }
  # Accueil commun (REC-01, Q-L2-1) : l'entité partage son registre avec les autres entités du site qui l'ont
  # activé elles aussi ; désactivé par défaut.
  attribute :shared_registry, :boolean, default: false
  # Liste de surveillance partagée entre les entités du site (SEC-04) : chaque administrateur l'active pour son entité ;
  # le partage n'existe qu'entre entités qui l'ont TOUTES DEUX activé, et cesse dès que l'une le retire.
  attribute :shared_watchlist, :boolean, default: false
  # Contrôle d'accès sur ce site (REC-05/06) : badges émis seulement s'il est actif ; échéance = fin prévue + marge
  # (Q-L2-6 : 30 min, jamais au-delà de 23 h 59 du jour) ; profil du bâtiment pour un badge manuel (Q-L2-14).
  attribute :access_control, :boolean, default: false
  attribute :badge_margin_min, :integer, default: 30
  attribute :default_access_profile, :string
  # Étiquette visiteur (REC-07, Q3) : format du support de l'imprimante du site, 62 × 100 mm par défaut.
  # Wi-Fi invité (NOT-03, INT-04) : identifiants remis à l'arrivée sur ce site, selon le type de visiteur.
  attribute :wifi_enabled, :boolean, default: false
  # Mode « visiteurs attendus uniquement » (KIO-13) : le kiosque n'accepte que les visiteurs pré-annoncés et renvoie les
  # autres vers l'accueil ; l'enregistrement sans rendez-vous et la recherche d'hôte sont refusés côté serveur.
  attribute :expected_only, :boolean, default: false
  # Rappel au visiteur la veille de sa visite (VIS-14) : envoyé à partir de l'heure réglée, dans le fuseau du site.
  attribute :reminder_enabled, :boolean, default: true
  attribute :reminder_at, :string, default: "17:00"
  # Alerte à l'hôte si son visiteur n'a pas pointé sa sortie à l'heure prévue (REC-09), après une marge en minutes.
  attribute :overstay_alert, :boolean, default: true
  attribute :overstay_margin_min, :integer, default: 30
  # Relance du destinataire d'un colis non retiré (OPT-01), en heures après le dernier avis ; 0 = aucune relance.
  attribute :parcel_reminder_hours, :integer, default: 24
  # Adresse de l'accueil de ce site (V2 point 11, décision Q9) : en copie des avis de colis ; destinataire principal quand
  # le destinataire du colis n'a pas d'adresse. Vide : la personne qui a enregistré le colis est mise en copie.
  attribute :reception_email, :string
  # Présence des employés par QR (OPT-02) : désactivée par défaut (donnée RH, à décider avec les RH).
  attribute :employee_presence, :boolean, default: false
  attribute :label_width_mm, :integer, default: 62
  attribute :label_height_mm, :integer, default: 100

  validates :hosts_mode, inclusion: { in: HOSTS_MODES }
  validates :reminder_at, format: { with: /\A(?:[01]\d|2[0-3]):[0-5]\d\z/ }
  validates :badge_margin_min, numericality: { only_integer: true, in: 0..240 }
  validates :overstay_margin_min, numericality: { only_integer: true, in: 0..240 }
  validates :parcel_reminder_hours, numericality: { only_integer: true, in: 0..168 }
  validates :label_width_mm, numericality: { only_integer: true, in: 25..110 }
  validates :label_height_mm, numericality: { only_integer: true, in: 25..160 }
  validates :reception_email, length: { maximum: 254 }, format: { with: /\A[^@\s,;<>"]+@[^@\s,;<>"]+\.[^@\s,;<>"]+\z/ }, allow_blank: true
  validates :default_access_profile, length: { maximum: 64 }, format: { with: /\A[\w.:-]*\z/ }, allow_nil: true
  validate :host_logins_valid
  validate :texts_valid
  validate :colors_valid
  validate { errors.add(:policy_kinds, :invalid) unless policy_kinds.is_a?(Array) && (policy_kinds.map(&:to_s) - Policy::KINDS).empty? }

  def self.load(hash)
    hash = (hash || {}).to_h.stringify_keys
    new(hash.slice(*attribute_names))
  end

  # Fusionne des changements partiels (formulaire) et normalise : logins en minuscules sans doublon,
  # textes vides retirés.
  def merge(changes)
    self.class.load(to_h.merge(changes.to_h.stringify_keys.slice(*self.class.attribute_names)))
  end

  def to_h
    {
      "default_site" => default_site,
      "hosts_mode" => hosts_mode,
      "host_logins" => normalized_logins,
      "texts" => normalized_texts,
      "texts_doc" => normalized_texts_doc,
      "colors" => normalized_colors,
      "policy_kinds" => Policy::KINDS & Array(policy_kinds).map(&:to_s),
      "shared_registry" => shared_registry,
      "shared_watchlist" => shared_watchlist,
      "access_control" => access_control,
      "badge_margin_min" => badge_margin_min,
      "default_access_profile" => default_access_profile.presence,
      "wifi_enabled" => wifi_enabled,
      "expected_only" => expected_only,
      "reminder_enabled" => reminder_enabled,
      "reminder_at" => reminder_at,
      "overstay_alert" => overstay_alert,
      "overstay_margin_min" => overstay_margin_min,
      "parcel_reminder_hours" => parcel_reminder_hours,
      "reception_email" => reception_email.to_s.strip.downcase.presence,
      "employee_presence" => employee_presence,
      "label_width_mm" => label_width_mm,
      "label_height_mm" => label_height_mm
    }
  end

  # Texte du site dans une langue, avec repli sur la langue par défaut de l'application.
  def text(key, locale = I18n.locale)
    values = normalized_texts[key.to_s] || {}
    values[locale.to_s].presence || values[I18n.default_locale.to_s].presence
  end

  # Profil et contexte de variables d'un texte du site (config/rich_text_schema.yml : site_text.<clé>).
  def self.rich(key) = { profile: :short, context: "site_text.#{key}" }

  # Documents d'un texte du site par langue (enregistrés, sinon texte d'origine converti à la lecture).
  def text_documents(key)
    RichText::Translations.documents(normalized_texts_doc[key.to_s], normalized_texts[key.to_s], **self.class.rich(key))
  end

  # Textes soumis par l'éditeur riche ({ clé => { langue => SeuilDoc } }, clés envoyées seulement) → changements à
  # fusionner (merge) : documents et texte brut de chaque clé envoyée ; les autres clés restent telles quelles.
  # Lève RichText::Document::Invalid.
  def rich_text_changes(input, values: {})
    docs = normalized_texts_doc
    texts = normalized_texts
    input.to_h.stringify_keys.slice(*TEXT_KEYS).each do |key, by_locale|
      key_docs, key_texts = begin
        RichText::Translations.assign(by_locale, **self.class.rich(key), values: values)
      rescue RichText::Document::Invalid => e
        raise e.with(field: key) # le champ refusé, pour l'afficher à côté de lui (geste du 08/12 08h40)
      end
      key_docs.empty? ? docs.delete(key) : docs[key] = key_docs
      key_texts.compact_blank.empty? ? texts.delete(key) : texts[key] = key_texts
    end
    { "texts" => texts, "texts_doc" => docs }
  end

  # Règle « hôtes disponibles » (ADM-03) : tous les hôtes de l'entité, ou une liste nominative.
  def host_allowed?(login)
    hosts_mode == "all" || normalized_logins.include?(login.to_s.downcase)
  end

  private

  def normalized_colors
    (colors.is_a?(Hash) ? colors : {}).to_h.stringify_keys.slice(*COLOR_KEYS).transform_values { |v| v.to_s.strip.downcase }.compact_blank
  end

  def colors_valid
    return errors.add(:colors, :invalid) unless colors.is_a?(Hash) && (colors.keys.map(&:to_s) - COLOR_KEYS).empty?

    normalized_colors.each do |key, value|
      next errors.add(:colors, :invalid) unless value.match?(ColorContrast::HEX)

      # Texte réellement posé sur la couleur (blanc ou noir, ADR-0027) ; la couleur nommée dans la langue de l'écran.
      ratio = ColorContrast.readable_ratio(value)
      next if ratio >= ColorContrast::AA

      errors.add(:base, :colors_contrast, key: Tenant.human_attribute_name("color_#{key}"), ratio: ratio, minimum: ColorContrast::AA)
    end
  end

  def normalized_logins
    Array(host_logins).map { |l| l.to_s.strip.downcase }.compact_blank.uniq
  end

  def normalized_texts
    (texts.is_a?(Hash) ? texts : {}).to_h.stringify_keys.slice(*TEXT_KEYS).transform_values do |values|
      (values.is_a?(Hash) ? values : {}).to_h.stringify_keys.slice(*Tenant::SUPPORTED_LOCALES)
                                        .transform_values { |v| v.to_s.strip }.compact_blank
    end.compact_blank
  end

  def normalized_texts_doc
    (texts_doc.is_a?(Hash) ? texts_doc : {}).to_h.stringify_keys.slice(*TEXT_KEYS).transform_values do |values|
      RichText::Translations.normalize(values).compact_blank
    end.compact_blank
  end

  def host_logins_valid
    unless host_logins.is_a?(Array)
      errors.add(:host_logins, :invalid)
      return
    end
    logins = normalized_logins
    errors.add(:host_logins, :too_long, count: HOSTS_MAX) if logins.size > HOSTS_MAX
    errors.add(:host_logins, :invalid) unless logins.all? { |l| l.match?(LOGIN_FORMAT) }
    errors.add(:host_logins, :blank) if hosts_mode == "list" && logins.empty?
  end

  def texts_valid
    unless texts.is_a?(Hash)
      errors.add(:texts, :invalid)
      return
    end
    unknown = texts.keys.map(&:to_s) - TEXT_KEYS
    errors.add(:texts, :invalid) if unknown.any?
    rich = normalized_texts_doc
    normalized_texts.each do |key, values|
      next if rich.key?(key) # texte tiré d'un document : limites du profil court (RichText::Schema), pas TEXT_MAX
      errors.add(:texts, :too_long, count: TEXT_MAX) if values.values.any? { |v| v.length > TEXT_MAX }
    end
    texts_doc_valid(rich)
  end

  def texts_doc_valid(rich)
    return errors.add(:texts_doc, :invalid) unless texts_doc.is_a?(Hash) && (texts_doc.keys.map(&:to_s) - TEXT_KEYS).empty?

    rich.each { |key, by_locale| by_locale.each_value { |doc| RichText::Document.parse(doc, **self.class.rich(key)) } }
  rescue RichText::Document::Invalid => e
    errors.add(:texts_doc, :invalid, message: e.errors.join(", "))
  end
end
