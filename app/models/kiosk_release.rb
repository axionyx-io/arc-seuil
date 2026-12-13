# frozen_string_literal: true

# Version publiée de la tablette (point 18 de la V2, ADR-0031) : instantané immuable, par entité et par site, de tout ce
# que la tablette affiche (« parts » : apparence, parcours, textes), servi à partir de `publish_at`. Le brouillon vit dans
# les tables de chaque lot ; seule une version d'ici atteint la tablette (KioskPublication).
#
# Version EFFECTIVE à l'instant t : la plus récente non annulée dont `publish_at <= t` (calculée, jamais basculée par une
# tâche : une tâche en retard ne retarde aucune tablette). La tâche KioskReleaseTickJob ne fait que les états et le journal.
class KioskRelease < ApplicationRecord
  include TenantScoped
  include HasPublicId

  STATES = %w[scheduled published superseded cancelled].freeze
  LIVE_STATES = %w[scheduled published superseded].freeze
  SCHEMA = 1
  # Un parcours commencé sur la version précédente reste accepté par le serveur pendant ce délai après son remplacement
  # (réponse §8 d'Axionyx) : jamais un visiteur refusé parce qu'une publication est tombée pendant
  # qu'il signait.
  PREVIOUS_GRACE = 30.minutes

  belongs_to :site
  belongs_to :author, class_name: "User", optional: true
  belongs_to :cancelled_by, class_name: "User", optional: true
  # Fichiers du thème (logo, fond) servis par cette version (DECISIONS Axionyx 03h52 : tout ce que la tablette affiche
  # attend « Publier »). Le MÊME blob que la fiche, rattaché aussi ici : remplacer ou retirer le logo de la fiche ne
  # l'efface pas tant qu'une version le porte (Active Storage ne purge pas un blob encore rattaché, clé étrangère).
  has_many_attached :theme_assets

  validates :state, inclusion: { in: STATES }
  validates :number, numericality: { only_integer: true, greater_than: 0 }
  validates :publish_at, :snapshot, :snapshot_sha256, presence: true
  validate :snapshot_shape

  before_validation :seal_snapshot, on: :create

  scope :live, -> { where(state: LIVE_STATES) }
  scope :for_site, ->(site) { where(site: site) }
  scope :newest_first, -> { order(publish_at: :desc, number: :desc) }

  # Versions dont la part « journeys » cite ce type de visiteur (V2-14) ; public_id est un UUID, sans guillemet.
  scope :citing_visitor_type, ->(type) { where("JSON_CONTAINS_PATH(snapshot, 'one', ?)", %($.parts.journeys.types."#{type.public_id}")) }

  # Versions servies à l'instant `at`, la plus récente en premier.
  def self.served(site, at: Time.current)
    live.for_site(site).where(publish_at: ..at).newest_first
  end

  def self.effective(site, at: Time.current)
    served(site, at: at).first
  end

  def self.scheduled_for(site)
    where(site: site, state: "scheduled").first
  end

  # JSON canonique (clés triées à toute profondeur) : base de l'empreinte, indépendante de l'ordre d'écriture.
  def self.canonical(value)
    case value
    when Hash then value.to_h { |k, v| [ k.to_s, canonical(v) ] }.sort.to_h
    when Array then value.map { |v| canonical(v) }
    else value
    end
  end

  def self.digest(snapshot)
    Digest::SHA256.hexdigest(canonical(snapshot).to_json)
  end

  def parts
    snapshot.is_a?(Hash) ? snapshot.fetch("parts", {}) : {}
  end

  def part(key)
    parts[key.to_s]
  end

  # Blob gardé par cette version pour un fichier du thème, reconnu par sa version servie (empreinte courte, comme l'URL).
  def theme_asset_blob(version)
    theme_assets.blobs.find { |blob| SiteTenant.asset_version_of(blob) == version }
  end

  # Rattache un blob à cette version sans réenregistrer la ligne (instantané immuable) ; une seule fois par blob.
  def keep_theme_asset!(blob)
    return if blob.nil? || theme_assets.blobs.exists?(blob.id)

    ActiveStorage::Attachment.create!(name: "theme_assets", record: self, blob: blob)
  end

  # Empreinte courte servie à la tablette (comme config_version).
  def short_sha
    snapshot_sha256.to_s.first(16)
  end

  def scheduled?
    state == "scheduled"
  end

  def intact?
    snapshot_sha256 == self.class.digest(snapshot)
  end

  private

  def seal_snapshot
    return unless snapshot.is_a?(Hash)

    self.snapshot = self.class.canonical(snapshot)
    self.snapshot_sha256 = self.class.digest(snapshot)
  end

  def snapshot_shape
    return if snapshot.is_a?(Hash) && snapshot["schema"] == SCHEMA && snapshot["parts"].is_a?(Hash)

    errors.add(:snapshot, :invalid)
  end
end
