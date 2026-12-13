# frozen_string_literal: true

# Site physique (un accueil). Partagé par plusieurs entités via site_tenants (ADM-02). Les champs du
# bâtiment (nom, adresse, fuseau, plans d'accès et de parking) sont communs à toutes ses entités ; chaque
# entité y garde ses propres réglages (SiteTenant#site_settings, ADM-03).
class Site < ApplicationRecord
  include HasPublicId

  PLANS = %w[access_plan parking_plan].freeze

  has_many :site_tenants, dependent: :destroy
  has_many :tenants, through: :site_tenants
  has_many :kiosks, dependent: :destroy
  has_one_attached :access_plan
  has_one_attached :parking_plan

  validates :name, presence: true, length: { maximum: 120 }, format: { without: /[\r\n]/ } # sujet des e-mails, .ics
  validates :address, length: { maximum: 500 }
  validates :time_zone, presence: true
  validate :assembly_points_valid
  validate { errors.add(:time_zone, :invalid) if time_zone.present? && ActiveSupport::TimeZone[time_zone].nil? }

  def shared?
    site_tenants.size > 1
  end

  def site_tenant_for(tenant)
    site_tenants.find { |st| st.tenant_id == tenant&.id }
  end

  def served_by?(tenant)
    site_tenant_for(tenant).present?
  end

  # Une entité gère les champs du bâtiment si elle en est l'entité principale ou la seule occupante.
  def managed_by?(tenant)
    site_tenant = site_tenant_for(tenant)
    site_tenant.present? && (site_tenant.primary || site_tenants.size == 1)
  end

  def zone
    ActiveSupport::TimeZone[time_zone]
  end

  ASSEMBLY_POINTS_MAX = 20

  # Points de rassemblement du bâtiment (URG-03, Q-L2-8) : [{ "key", "name_i18n" => { fr, de, en } }].
  def assembly_point_list
    Array(assembly_points).select { |p| p.is_a?(Hash) && p["key"].present? }
  end

  def assembly_point_name(key, locale = I18n.locale)
    point = assembly_point_list.find { |p| p["key"] == key.to_s }
    point && (point.dig("name_i18n", locale.to_s).presence || point.dig("name_i18n", "fr").presence || point["key"])
  end

  # Entrées du bâtiment (ADM-16) : [{ "key", "name_i18n", "waiting_area_i18n", "notify_emails" }] ; la première est
  # l'entrée par défaut (poste d'accueil, kiosque sans entrée). Un site sans liste a une entrée implicite « principale ».
  ENTRANCES_MAX = 10
  NOTIFY_EMAILS_MAX = 5
  DEFAULT_ENTRANCE = { "key" => "principale", "name_i18n" => { "fr" => "Entrée principale", "de" => "Haupteingang", "en" => "Main entrance" },
                       "waiting_area_i18n" => {}, "notify_emails" => [] }.freeze
  before_validation { self.entrances = [ DEFAULT_ENTRANCE ] if entrances.blank? }
  validate :entrances_valid
  # Une clé d'entrée n'est JAMAIS réutilisée : une clé retirée reste réservée (des passages la portent encore) ; sinon
  # d'anciens passages se rattacheraient à une autre entrée (revue CDC 273be21, variante).
  before_validation :retire_removed_entrance_keys, if: :entrances_changed?
  validate :entrance_keys_never_reused
  # Entrée supprimée : ses kiosques passent à l'entrée par défaut.
  after_save do
    next unless saved_change_to_entrances?

    kiosks.where.not(entrance_key: entrance_list.map { |e| e["key"] }).update_all(entrance_key: default_entrance_key) # rubocop:disable Rails/SkipsModelValidations
  end

  def entrance_list
    list = Array(entrances).select { |e| e.is_a?(Hash) && e["key"].present? }
    list.presence || [ DEFAULT_ENTRANCE ]
  end

  def default_entrance_key = entrance_list.first["key"]
  def entrance(key) = entrance_list.find { |e| e["key"] == key.to_s }
  # Clé d'entrée d'un passage telle qu'on peut s'y fier : nil si l'entrée n'existe plus (supprimée, clé d'avant la
  # migration). Une entrée inconnue vaut « sans entrée » PARTOUT : sur chaque liste d'urgence filtrée, sous chaque filtre
  # du registre, jamais citée dans un avis (MEDIUM revues 273be21).
  def known_entrance_key(key) = entrance(key) && key.to_s
  def multiple_entrances? = entrance_list.size > 1

  def entrance_name(key, locale = I18n.locale)
    entry = entrance(key) || entrance_list.first
    entry.dig("name_i18n", locale.to_s).presence || entry.dig("name_i18n", "fr").presence || entry["key"]
  end

  # Lieu d'attente d'une entrée en contenu riche (V2 point 15) : documents par langue (enregistrés, sinon texte converti).
  def self.waiting_area_documents(entrance)
    RichText::Translations.documents(entrance.to_h["waiting_area_doc_i18n"], entrance.to_h["waiting_area_i18n"], **SiteSettings.rich(:waiting_area))
  end

  def entrance_waiting_area(key, locale = I18n.locale)
    entry = entrance(key)
    entry && (entry.dig("waiting_area_i18n", locale.to_s).presence || entry.dig("waiting_area_i18n", "fr").presence)
  end

  private

  def entrance_keys(list)
    Array(list).filter_map { |e| e.is_a?(Hash) && e["key"].presence }
  end

  def retire_removed_entrance_keys
    before = entrances_was.blank? ? [ DEFAULT_ENTRANCE["key"] ] : entrance_keys(entrances_was)
    removed = before - entrance_keys(entrances)
    self.retired_entrance_keys = (Array(retired_entrance_keys) + removed).uniq if removed.any?
  end

  def entrance_keys_never_reused
    errors.add(:entrances, :key_reused) if (entrance_keys(entrances) & Array(retired_entrance_keys)).any?
  end

  def entrances_valid
    return if entrances.nil?
    return errors.add(:entrances, :invalid) unless entrances.is_a?(Array) && entrances.size.between?(1, ENTRANCES_MAX)

    keys = entrances.map { |e| e.is_a?(Hash) ? e["key"].to_s : "" }
    valid = keys.all? { |k| k.match?(/\A[a-z0-9_-]{1,32}\z/) } && keys.uniq.size == keys.size && entrances.all? do |e|
      e["name_i18n"].is_a?(Hash) && e["name_i18n"]["fr"].to_s.strip.length.between?(1, 80) &&
        # Lieu d'attente tiré d'un document (V2 point 15) : limites du profil court, document validé ci-dessous.
        e["waiting_area_i18n"].to_h.values.all? { |v| v.to_s.length <= (e["waiting_area_doc_i18n"].present? ? 2000 : 200) } &&
        Array(e["notify_emails"]).size <= NOTIFY_EMAILS_MAX && Array(e["notify_emails"]).all? { |m| m.to_s.match?(URI::MailTo::EMAIL_REGEXP) }
    end
    errors.add(:entrances, :invalid) unless valid && waiting_area_documents_valid?
  end

  def waiting_area_documents_valid?
    entrances.all? do |e|
      docs = e.is_a?(Hash) ? e["waiting_area_doc_i18n"] : nil
      next true if docs.nil?
      next false unless docs.is_a?(Hash) && (docs.keys.map(&:to_s) - Tenant::SUPPORTED_LOCALES).empty?

      docs.each_value { |doc| RichText::Document.parse(doc, **SiteSettings.rich(:waiting_area)) }
      true
    rescue RichText::Document::Invalid
      false
    end
  end

  def assembly_points_valid
    return if assembly_points.nil?
    return errors.add(:assembly_points, :invalid) unless assembly_points.is_a?(Array) && assembly_points.size <= ASSEMBLY_POINTS_MAX

    keys = assembly_points.map { |p| p.is_a?(Hash) ? p["key"].to_s : "" }
    valid = keys.all? { |k| k.match?(/\A[a-z0-9_-]{1,32}\z/) } && keys.uniq.size == keys.size &&
            assembly_points.all? { |p| p["name_i18n"].is_a?(Hash) && p["name_i18n"]["fr"].to_s.strip.length.between?(1, 80) }
    errors.add(:assembly_points, :invalid) unless valid
  end
end
