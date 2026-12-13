# frozen_string_literal: true

# Entité cliente : société d'un groupe, locataire d'un bâtiment ou client Cloud (ADM-01).
class Tenant < ApplicationRecord
  include HasPublicId

  SUPPORTED_LOCALES = I18n.available_locales.map(&:to_s).freeze
  PRIVACY_TEXT_MAX = 2000

  has_many :site_tenants, dependent: :destroy
  has_many :sites, through: :site_tenants
  has_many :role_assignments, dependent: :destroy
  has_many :users, -> { distinct }, through: :role_assignments
  has_many :roles, dependent: :destroy
  has_many :api_tokens, dependent: :destroy

  # Réglages techniques (plan du lot 4, vague 0) : surcharge d'adaptateur par domaine, {"adapters" => {"sms" => "…"}}
  # (Seuil::Adapters.tenant_override). Posés par la maintenance ou la console Cloud, jamais par un écran de l'entité.
  # « sms_country_codes » : indicatifs de pays permis pour les SMS de l'entité (anti-pompage, NOT-07), sinon ceux de la
  # plateforme (SMS_ALLOWED_COUNTRY_CODES).
  SETTINGS_KEYS = %w[adapters sms_country_codes demo_outages].freeze # demo_outages : panne simulée, démonstration seulement (DemoOutage)
  # Badges des visiteurs (V2-13, Axionyx 02/12, décision A9 : « Exhaust » = Exos) : aucun badge, numéro saisi par l'accueil
  # (BadgeNumber, aucun appel Exos), ou badge du contrôle d'accès Exos (BadgeLifecycle, comportement d'avant, valeur des
  # entités existantes) ; une entité nouvelle naît en « number » (défaut de la colonne, décision d'Axionyx 19h45).
  BADGE_MODES = %w[none number exos].freeze

  # Compte de passerelle SMS propre à l'entité (INT-12, CDC §3.2 l. 126) : sans lui, l'entité envoie par le compte de la
  # plateforme (celui d'Axionyx en Cloud, SMS_GATEWAY_*). Compte, jeton et expéditeur, chiffrés ; le fournisseur et son
  # adresse restent ceux de la plateforme (config/sms_contract.yml). Posé par `bin/rails seuil:sms:credentials` (ou la
  # console Cloud), jamais par un écran de l'entité, et journalisé sans le jeton.
  SMS_CREDENTIAL_KEYS = %w[account token sender].freeze
  serialize :sms_gateway_credentials, coder: JSON
  encrypts :sms_gateway_credentials

  before_validation :default_locales
  # Couleurs de l'entité (ADM-06, KIO-01 : écran de bienvenue aux couleurs de l'entité, lien visiteur, carte Wallet) :
  # mêmes clés et même règle de contraste AA que les couleurs propres d'un site (SiteSettings), en minuscules.
  normalizes :colors, with: ->(value) { value.is_a?(Hash) ? value.to_h.stringify_keys.transform_values { |v| v.to_s.strip.downcase }.compact_blank : value }
  normalizes :settings, with: ->(value) { value.is_a?(Hash) ? value.deep_stringify_keys : value }
  # Ancre de la chaîne d'audit créée avec l'entité (G5 SECU-06) : le verrou de chaîne porte toujours sur une ligne qui
  # existe.
  after_create { AuditAnchor.create!(tenant_id: id) }

  # Le nom figure dans les objets d'e-mail : jamais de retour à la ligne (injection d'en-têtes, relecture b15).
  validates :name, presence: true, length: { maximum: 120 }, format: { without: /[\r\n]/ }
  validates :slug, presence: true, uniqueness: true, format: { with: /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/ }
  validates :default_locale, inclusion: { in: SUPPORTED_LOCALES }
  validates :badge_mode, inclusion: { in: BADGE_MODES }
  validate :locales_supported
  validate :privacy_text_valid
  # Jugées à l'enregistrement depuis l'écran « Entité » (contexte :settings_screen) et seulement quand elles changent :
  # une couleur posée avant la règle (seeds, console) ne bloque jamais un autre réglage.
  validate :colors_valid, on: :settings_screen, if: :colors_changed?
  # Revue de sécurité du 27/11 (L2) : jamais le nom d'une autre entité (casse et espaces ignorés) — sur un hall partagé,
  # les visiteurs choisiraient la mauvaise entité au kiosque et leurs données iraient chez elle.
  validate :name_not_taken, on: :settings_screen, if: :name_changed?
  # Mode démonstration (SEUIL_DEMO_MODE=1) : jamais une entité réelle, seulement les entités fictives des seeds. Refus porté
  # par le NOM (seul champ de l'écran « Entité ») et qui cite les noms réellement admis (28/11).
  validate do
    errors.add(:name, :demo_only, names: Seuil::Demo.admitted_names(slug).join(", ")) if Seuil::Demo.enabled? && !Seuil::Demo.fictitious?(slug, name)
  end
  validate :settings_valid, if: :settings_changed? # construit des adaptateurs : seulement quand le réglage change (revue 14e50a1)
  validate :sms_gateway_credentials_valid

  scope :active, -> { where(active: true) }

  # Liens publics de l'entité (Seuil V2 points 7-8, décision Q7, Axionyx 02/12) : « Installation interne : aucun lien
  # externe » coupe TOUT lien public (signature à l'avance, page personnelle /visit/:token, Wallet, confidentialité en
  # ligne, QR « continuer sur mon téléphone » KIO-14) ; la signature à l'avance et le pass Wallet ne valent qu'en dehors.
  # Le QR d'arrivée de l'invitation reste : il est lu par la tablette sur place (décision G3).
  def external_links? = !internal_install
  def policy_presign_enabled? = external_links? && policy_presign
  def wallet_pass_enabled? = external_links? && wallet_pass

  # Texte de confidentialité affiché au visiteur (RGPD), dans sa langue ou la langue par défaut de l'entité.
  # Lecture par l'accesseur unique PrivacyNotice (texte publié).
  def privacy(locale = I18n.locale) = PrivacyNotice.published_text(self, locale)

  # Site par défaut de l'entité (réglage « site par défaut », sinon son premier site) : fuseau des écrans sans site propre,
  # et exemples des données « entité » et « site » de l'éditeur riche (jamais le nom d'une autre entité ; geste du 08/12).
  # Calculé une fois par objet (entité de la requête : contexte du back-office, aperçu ; revue ac-m1 du 08/12).
  def default_site
    return @default_site if defined?(@default_site)

    sites = Site.joins(:site_tenants).where(site_tenants: { tenant_id: id }).order(:id).to_a
    @default_site = sites.find { |site| site.site_tenant_for(self).site_settings.default_site } || sites.first
  end

  # Confidentialité en contenu riche (V2 point 15) : profil long, données de l'entité et du site seulement.
  PRIVACY_RICH = { profile: :long, context: "privacy" }.freeze

  # Documents par langue (enregistrés, sinon texte d'origine converti à la lecture, sans réécriture).
  def privacy_documents = RichText::Translations.documents(privacy_doc, privacy_text, **PRIVACY_RICH)

  # Documents soumis par l'éditeur : document par langue, texte brut tenu à jour dans privacy_text.
  def assign_privacy_documents(input)
    docs, texts = RichText::Translations.assign(input, **PRIVACY_RICH, values: { "tenant.name" => name })
    self.privacy_doc = docs.presence
    self.privacy_text = texts
    self
  end

  # Identifiants propres de l'entité, ou nil : le compte de la plateforme s'applique.
  def sms_gateway_override
    creds = sms_gateway_credentials
    creds.is_a?(Hash) && creds["token"].present? ? creds.slice(*SMS_CREDENTIAL_KEYS).symbolize_keys : nil
  end

  # La suppression d'une entité (opération de maintenance) détruit ses données sous sa propre portée.
  def destroy
    ActsAsTenant.with_tenant(self) { super }
  end

  private

  def default_locales
    self.locales = SUPPORTED_LOCALES.dup if locales.blank?
    self.default_locale ||= locales.first
  end

  def locales_supported
    return if locales.is_a?(Array) && locales.all? { |l| SUPPORTED_LOCALES.include?(l.to_s) } && locales.include?(default_locale)

    errors.add(:locales, :invalid)
  end

  def name_not_taken
    key = ->(value) { value.to_s.squish.downcase }
    errors.add(:name, :taken_by_other_tenant) if Tenant.where.not(id: id).pluck(:name).any? { |other| key.(other) == key.(name) }
  end

  def privacy_text_valid
    return privacy_documents_valid if privacy_doc.present?
    return if privacy_text.nil?
    return errors.add(:privacy_text, :invalid) unless privacy_text.is_a?(Hash) && (privacy_text.keys.map(&:to_s) - SUPPORTED_LOCALES).empty?

    errors.add(:privacy_text, :too_long, count: PRIVACY_TEXT_MAX) if privacy_text.values.any? { |v| v.to_s.length > PRIVACY_TEXT_MAX }
  end

  # Texte riche : limites du profil long (RichText::Schema), pas celles du texte d'avant (2000 caractères).
  def privacy_documents_valid
    return errors.add(:privacy_doc, :invalid) unless privacy_doc.is_a?(Hash) && (privacy_doc.keys.map(&:to_s) - SUPPORTED_LOCALES).empty?

    privacy_doc.each_value { |doc| RichText::Document.parse(doc, **PRIVACY_RICH) }
  rescue RichText::Document::Invalid => e
    errors.add(:privacy_doc, :invalid, message: e.errors.join(", "))
  end

  def colors_valid
    return if colors.nil?
    return errors.add(:colors, :invalid) unless colors.is_a?(Hash) && (colors.keys - SiteSettings::COLOR_KEYS).empty?

    colors.each do |key, value|
      next errors.add(:colors, :invalid) unless value.match?(ColorContrast::HEX)

      ratio = ColorContrast.readable_ratio(value) # texte réellement affiché : blanc ou noir (ADR-0027)
      next if ratio >= ColorContrast::AA

      # Sur :base : le message nomme déjà la couleur (« Couleur principale : contraste … »), sans préfixe « Couleurs ».
      errors.add(:base, :colors_contrast, key: self.class.human_attribute_name("color_#{key}"), ratio: ratio, minimum: ColorContrast::AA)
    end
  end

  # Clés connues seulement ; chaque surcharge désigne un domaine et un adaptateur qui existent.
  def settings_valid
    return if settings.nil?
    return errors.add(:settings, :invalid) unless settings.is_a?(Hash) && (settings.keys - SETTINGS_KEYS).empty?

    adapters = settings["adapters"]
    valid = adapters.nil? || (adapters.is_a?(Hash) && adapters.all? { |domain, name| Seuil::Adapters.known?(domain, name) })
    # En production, une entité ne passe jamais sur un adaptateur SIMULÉ : son contrôle d'accès, son Wi-Fi ou ses
    # envois seraient simulés sans que personne l'ait décidé à l'écran (G5 du 13/11, LOW 2). Jugé sur l'instance, pas
    # sur le nom (revue v0, LOW) : un connecteur réel pointé sur le simulateur fourni (Exos) l'est aussi.
    valid &&= !(Seuil::Adapters.simulation_refused? && adapters.to_h.any? { |domain, name| simulated_adapter?(domain, name) })
    codes = settings["sms_country_codes"]
    valid &&= codes.nil? || (codes.is_a?(Array) && codes.size.between?(1, 20) && codes.all? { |c| c.to_s.match?(/\A[1-9][0-9]{0,2}\z/) })
    outages = settings["demo_outages"]
    valid &&= outages.nil? || (outages.is_a?(Hash) && outages.all? { |domain, down| DemoOutage::DOMAINS.include?(domain) && [ true, false ].include?(down) })
    errors.add(:settings, :invalid) unless valid
  end

  # Adaptateur simulé, ou impossible à construire avec le réglage de l'installation (alors jamais accepté en production).
  def simulated_adapter?(domain, name)
    Seuil::Adapters.for(domain, name: name).simulated?
  rescue ActiveRecord::ActiveRecordError
    raise # jamais une erreur de base avalée
  rescue StandardError
    true
  end

  # Jeu complet (jeton et expéditeur ; compte si le contrat authentifie par compte), valeurs courtes d'une seule ligne.
  def sms_gateway_credentials_valid
    creds = sms_gateway_credentials
    return if creds.nil?

    valid = creds.is_a?(Hash) && (creds.keys - SMS_CREDENTIAL_KEYS).empty? &&
            creds.values.all? { |v| v.is_a?(String) && v.length <= 255 && !v.match?(/[\r\n]/) } &&
            creds["token"].present? && creds["sender"].present?
    valid &&= creds["account"].present? if Seuil::Adapters::Sms::Gateway.contract.dig(:auth, :scheme).to_s == "basic"
    errors.add(:sms_gateway_credentials, :invalid) unless valid
  end
end
