# frozen_string_literal: true

# Tablette d'accueil liée à un site (SECU-05). Activation par code à usage unique (ADM-11), puis
# jeton d'appareil (empreinte seule en base) révocable ; battement last_seen_at pour le statut.
class Kiosk < ApplicationRecord
  include HasPublicId
  include TokenDigestable

  ACTIVATION_CODE_TTL = 15.minutes
  ACTIVATION_CODE_ALPHABET = %w[A B C D E F G H J K L M N P Q R S T U V W X Y Z 2 3 4 5 6 7 8 9].freeze
  ONLINE_WINDOW = 2.minutes

  belongs_to :site

  validates :name, presence: true, length: { maximum: 120 }
  # Entrée du site à laquelle appartient la tablette (ADM-16) ; par défaut la première.
  before_validation { self.entrance_key = site.default_entrance_key if site && (entrance_key.blank? || site.entrance(entrance_key).nil?) }
  validates :printer_name, length: { maximum: 120 }, allow_nil: true

  OFFLINE_ALERT_AFTER = 5.minutes

  # Kiosques actifs d'un site qui ont fonctionné dans les dernières 24 h mais ne répondent plus depuis 5 min (ADM-11) :
  # alerte à la réception, sans signaler une tablette éteinte la nuit ou jamais utilisée.
  def self.offline_alerts(site)
    active.where(site: site).where(last_seen_at: 24.hours.ago...OFFLINE_ALERT_AFTER.ago).order(:name)
  end

  scope :active, -> { where(revoked_at: nil).where.not(activated_at: nil) }

  # Génère un code d'activation lisible (8 caractères, sans ambiguïté) ; retourne le code en clair,
  # affiché une seule fois à l'administrateur.
  def issue_activation_code!
    code = Array.new(8) { ACTIVATION_CODE_ALPHABET.sample(random: SecureRandom) }.join
    update!(activation_code_digest: self.class.digest_token(code), activation_expires_at: ACTIVATION_CODE_TTL.from_now,
            device_token_digest: nil, activated_at: nil, revoked_at: nil)
    code
  end

  # Échange un code d'activation valide contre un jeton d'appareil (retourné en clair une seule fois).
  def self.activate!(code, user_agent: nil)
    kiosk = find_by_token(:activation_code_digest, code.to_s.upcase.delete("^A-Z0-9"))
    return nil if kiosk.nil? || kiosk.activation_expires_at.nil? || kiosk.activation_expires_at.past?

    token = generate_token
    kiosk.update!(device_token_digest: digest_token(token), activation_code_digest: nil, activation_expires_at: nil,
                  activated_at: Time.current, revoked_at: nil, last_seen_at: Time.current, user_agent: user_agent)
    [ kiosk, token ]
  end

  def self.authenticate(device_token)
    kiosk = find_by_token(:device_token_digest, device_token)
    kiosk if kiosk&.active?
  end

  def active?
    activated_at.present? && revoked_at.nil? && device_token_digest.present?
  end

  # Révocation : jeton d'appareil ET code d'activation en cours effacés ; un code émis avant ne
  # réactive plus la tablette, seul un code émis après la révocation le fait. Vrai si un code en cours a été effacé.
  # (Un nouveau code remplace toujours le précédent : une seule empreinte par borne.)
  def revoke!
    pending = activation_code_digest.present? && activation_expires_at&.future?
    update!(revoked_at: Time.current, device_token_digest: nil, activation_code_digest: nil, activation_expires_at: nil)
    pending == true
  end

  def touch_seen!
    update_column(:last_seen_at, Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # Point 18 de la V2 : ce que la tablette affiche et si un parcours y est en cours, remonté par le battement, sans
  # aucune donnée de visiteur (une empreinte de 16 caractères et des heures). `failed` : la tablette n'a pas pu charger
  # une nouvelle version (fichier, réseau) et garde l'ancienne (M16). Une seule écriture, sans validation : le battement
  # tourne toutes les 30 s sur chaque tablette.
  RELEASES_MAX = 20

  def report_display!(applied:, busy:, failed: nil, releases: nil, now: Time.current)
    applied = applied.to_s[/\A[0-9a-f]{16}\z/]
    failed = failed.to_s[/\A[0-9a-f]{16}\z/]
    changes = { last_seen_at: now }
    unless releases.nil?
      shas = Array(releases).filter_map { |sha| sha.to_s[/\A[0-9a-f]{16}\z/] }.uniq.first(RELEASES_MAX).sort
      changes[:applied_releases] = shas if shas != Array(applied_releases)
    end
    if applied && applied != applied_config_version
      changes[:applied_config_version] = applied
      changes[:applied_at] = now
    end
    changes[:busy_since] = busy ? (busy_since || now) : nil
    if failed
      changes[:failed_config_version] = failed
      changes[:failed_at] = now
    elsif applied && applied == failed_config_version
      changes[:failed_config_version] = changes[:failed_at] = nil
    end
    update_columns(changes) # rubocop:disable Rails/SkipsModelValidations
  end

  def online?
    last_seen_at.present? && last_seen_at > ONLINE_WINDOW.ago
  end
end
