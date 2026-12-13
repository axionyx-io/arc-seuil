# frozen_string_literal: true

# Rattachement d'une entité à un site, avec ses réglages propres (ADM-03/06), typés par SiteSettings, et son
# thème de kiosque (logo, fond : fichiers chiffrés au repos, SVG assaini avant stockage).
# Table technique globale : lue par le kiosque avant le choix de l'entité (KioskApp::SiteScope) ; le
# back-office n'y accède que pour l'entité courante (Admin::SitesController).
class SiteTenant < ApplicationRecord
  THEME_ASSETS = {
    "logo" => { types: %w[image/png image/jpeg image/svg+xml], max_bytes: 2.megabytes },
    # Second logo pour l'autre fond (clair ou sombre) : la tablette prend celui qui contraste le mieux avec le fond de sa
    # zone (DECISIONS Axionyx 03/12 04h17 : jamais de refus, un avertissement sous 3:1).
    "logo_alt" => { types: %w[image/png image/jpeg image/svg+xml], max_bytes: 2.megabytes },
    "background" => { types: %w[image/png image/jpeg], max_bytes: 5.megabytes }
  }.freeze
  DEFAULT_PRIMARY = "#1f4e79"

  belongs_to :site
  belongs_to :tenant
  # Phrase d'accès du Wi-Fi invité du site pour l'entité (adaptateur « DailyPassphrase », Q2) : secret chiffré.
  encrypts :wifi_passphrase, :wifi_passphrase_pending
  has_one_attached :logo
  has_one_attached :logo_alt
  has_one_attached :background

  validates :tenant_id, uniqueness: { scope: :site_id }
  validate :wifi_passphrase_strength, if: :wifi_passphrase_changed?
  # La date de la phrase ne bouge jamais sans changement réel de la phrase.
  validate { errors.add(:wifi_passphrase, :unchanged) if wifi_passphrase_updated_at_changed? && !wifi_passphrase_changed? && wifi_passphrase.present? }

  # Phrase du jour (Q2, G5 PC2) : de préférence générée par Seuil (generate_wifi_passphrase!, puis activée par
  # l'administrateur une fois posée sur le réseau). Saisie manuelle : 12 à 63 caractères (WPA2), 6 caractères différents,
  # au moins 3 classes (minuscules, majuscules, chiffres, autres) sauf à partir de 20 caractères, aucun motif courant,
  # et jamais une des WIFI_PASSPHRASE_HISTORY dernières phrases (empreintes HMAC, pas les phrases).
  WIFI_PASSPHRASE_ALPHABET = ("A".."Z").to_a + ("a".."z").to_a + ("2".."9").to_a - %w[I O l]
  WIFI_PASSPHRASE_HISTORY = 10
  WIFI_PASSPHRASE_COMMON = %w[password passwort motdepasse azerty qwerty qwertz 123456 654321 abcdef 000000 111111
                              wifi guest invite gast besucher visiteur visitor welcome bienvenue willkommen seuil].freeze

  # Toujours une phrase que wifi_passphrase_strength accepte : un tirage qui forme un motif courant (« gast », « wifi »… à
  # cheval sur deux groupes) ou trop peu de caractères différents est retiré (instabilité de la CI du 02/12).
  def self.random_wifi_passphrase
    loop do
      phrase = Array.new(4) { Array.new(4) { WIFI_PASSPHRASE_ALPHABET[SecureRandom.random_number(WIFI_PASSPHRASE_ALPHABET.size)] }.join }.join("-")
      return phrase unless weak_wifi_passphrase?(phrase)
    end
  end

  def self.weak_wifi_passphrase?(phrase)
    classes = [ /[a-z]/, /[A-Z]/, /\d/, /[^a-zA-Z\d]/ ].count { |pattern| phrase.match?(pattern) }
    folded = phrase.downcase.gsub(/[^a-z0-9]/, "")
    phrase.chars.uniq.size < 6 || (classes < 3 && phrase.length < 20) || WIFI_PASSPHRASE_COMMON.any? { |word| folded.include?(word) }
  end

  def self.wifi_passphrase_digest(phrase)
    OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key("seuil wifi passphrase", 32), phrase.to_s)
  end

  # Nouvelle phrase tirée au hasard (≈ 93 bits), EN ATTENTE : montrée à l'administrateur, qui la pose sur le réseau
  # invité puis l'active (activate_wifi_passphrase!) ; d'ici là, la phrase active ne change pas (G5 PC2).
  def generate_wifi_passphrase!
    phrase = self.class.random_wifi_passphrase
    update!(wifi_passphrase_pending: phrase)
    phrase
  end

  def activate_wifi_passphrase!
    raise ActiveRecord::RecordNotFound, "aucune phrase en attente" if wifi_passphrase_pending.blank?

    assign_wifi_passphrase(wifi_passphrase_pending)
    self.wifi_passphrase_pending = nil
    save!
  end

  # Phrase saisie ou activée : seule voie qui la date du jour ; une phrase récente (dont la phrase active) est refusée
  # (sinon la ressaisir chaque matin « débloquerait » la remise sans aucune rotation, G5 PC2).
  def assign_wifi_passphrase(value)
    value = value.to_s.strip
    if wifi_passphrase.present? && value == wifi_passphrase || recent_wifi_digests.include?(self.class.wifi_passphrase_digest(value))
      errors.add(:wifi_passphrase, :unchanged)
      raise ActiveRecord::RecordInvalid, self
    end
    self.wifi_passphrase = value
    self.wifi_passphrase_updated_at = Time.current
    self.wifi_passphrase_digests = ([ self.class.wifi_passphrase_digest(value) ] + recent_wifi_digests).first(WIFI_PASSPHRASE_HISTORY)
  end

  def recent_wifi_digests
    Array(wifi_passphrase_digests)
  end

  def site_settings
    SiteSettings.load(settings)
  end

  # Applique des changements partiels validés ; lève ActiveRecord::RecordInvalid avec les erreurs de
  # SiteSettings sinon.
  def update_settings!(changes)
    merged = site_settings.merge(changes)
    # Décision 23h46 : une entité encore sans version de tablette fige d'abord ce qui est EN SERVICE (version n°1) ;
    # le changement d'apparence ne va alors qu'au brouillon et n'agit qu'à la publication.
    KioskPublication.publish_initial!(self, strict: false) if merged.valid? && merged.to_h["colors"] != site_settings.to_h["colors"]
    unless merged.valid?
      merged.errors.full_messages.each { |message| errors.add(:base, message) }
      raise ActiveRecord::RecordInvalid, self
    end
    colors_changed = merged.to_h["colors"] != site_settings.to_h["colors"]
    update!(settings: merged.to_h)
    KioskLayout.clear_variants!(self) if colors_changed
  end

  # Thème du kiosque de cette entité sur ce site (ADM-06) : couleurs du site, sinon de l'entité, sinon
  # celles du produit ; textes d'accueil et de fin par langue ; version des fichiers pour le cache.
  def theme
    settings = site_settings
    tenant_colors = tenant.colors.is_a?(Hash) ? tenant.colors.slice(*SiteSettings::COLOR_KEYS) : {}
    colors = { "primary" => DEFAULT_PRIMARY }.merge(tenant_colors.compact_blank).merge(settings.to_h["colors"])
    {
      colors: colors,
      texts: settings.to_h["texts"].slice("welcome", "farewell"),
      assets: THEME_ASSETS.keys.index_with { |kind| asset_version(kind) }.compact
    }
  end

  def wifi_passphrase_strength
    phrase = wifi_passphrase.to_s
    return if phrase.empty?

    errors.add(:wifi_passphrase, :too_short, count: 12) if phrase.length < 12
    errors.add(:wifi_passphrase, :too_long, count: 63) if phrase.length > 63
    errors.add(:wifi_passphrase, :weak) if self.class.weak_wifi_passphrase?(phrase)
    errors.add(:wifi_passphrase, :unchanged) if wifi_passphrase_was.present? && phrase == wifi_passphrase_was
  end

  def asset_version(kind)
    attachment = public_send(kind)
    attachment.attached? ? self.class.asset_version_of(attachment.blob) : nil
  end

  def self.asset_version_of(blob)
    blob.checksum.to_s.first(12).tr("+/=", "-_.")
  end
end
