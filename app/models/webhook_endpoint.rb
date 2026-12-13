# frozen_string_literal: true

require "ipaddr"
require "resolv"

# Point de terminaison d'un webhook sortant (INT-08), par entité : URL HTTPS, secret de signature (chiffré, montré une
# seule fois à la création), événements choisis. Garde contre les requêtes vers l'intérieur du serveur (SSRF), vérifiée à
# l'enregistrement ET à chaque livraison (résolution DNS ; chaque adresse normalisée, une IPv4 dans une IPv6 est lue
# comme IPv4) : jamais une adresse de bouclage, de lien local (métadonnées d'hébergeur), réservée ou non routable ; les
# adresses PRIVÉES (10/8, 172.16/12 dont les réseaux Docker, 192.168/16, fc00::/7) seulement si le réglage
# SEUIL_WEBHOOKS_ALLOW_PRIVATE est posé (intranet d'une installation Community) ou si l'hôte figure dans
# SEUIL_WEBHOOKS_ALLOWED_HOSTS ; jamais par défaut (en Cloud, ce serait atteindre nos services internes, G5 du 13/11).
class WebhookEndpoint < ApplicationRecord
  include TenantScoped
  include HasPublicId

  EVENTS = %w[visit.created visit.updated visit.cancelled check_in.arrived check_in.left].freeze
  MAX_PER_TENANT = 10
  FORBIDDEN_RANGES = %w[127.0.0.0/8 ::1/128 0.0.0.0/8 169.254.0.0/16 fe80::/10 100.64.0.0/10 224.0.0.0/4 ff00::/8 ::/128
                        64:ff9b::/96 64:ff9b:1::/48 2002::/16 2001:db8::/32 240.0.0.0/4 255.255.255.255/32 192.0.0.0/24 198.18.0.0/15].map { |r| IPAddr.new(r) }.freeze
  PRIVATE_RANGES = %w[10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 fc00::/7].map { |r| IPAddr.new(r) }.freeze

  encrypts :secret
  has_many :deliveries, class_name: "WebhookDelivery", dependent: :delete_all

  attribute :events, :json, default: -> { EVENTS.dup }

  validates :url, presence: true, length: { maximum: 500 }
  validate :url_allowed
  validate { errors.add(:events, :invalid) unless events.is_a?(Array) && events.any? && (events - EVENTS).empty? }
  validate { errors.add(:base, :too_many) if new_record? && WebhookEndpoint.count >= MAX_PER_TENANT }

  scope :active, -> { where(active: true) }

  def self.generate_secret = SecureRandom.hex(32)

  # Adresses de l'hôte de l'URL ; vide si UNE est interdite, ou si aucune n'est trouvée (aucune livraison).
  def self.safe_addresses(uri)
    addresses = Resolv.getaddresses(uri.host.to_s)
    return [] if addresses.empty?

    private_ok = allow_private? || allowed_hosts.include?(uri.host.to_s.downcase)
    ips = addresses.map { |address| normalize(address) }
    return [] if ips.any? { |ip| ip.nil? || forbidden?(ip, private_ok) }

    ips.map(&:to_s)
  end

  # IPv4 portée par une IPv6 (::ffff:a.b.c.d, ::a.b.c.d) : lue comme l'IPv4 qu'elle désigne.
  def self.normalize(address)
    ip = IPAddr.new(address.to_s)
    ip.ipv4_mapped? || ip.ipv4_compat? ? ip.native : ip
  rescue IPAddr::Error
    nil
  end

  def self.forbidden?(ip, private_ok)
    FORBIDDEN_RANGES.any? { |range| range.family == ip.family && range.include?(ip) } ||
      (!private_ok && PRIVATE_RANGES.any? { |range| range.family == ip.family && range.include?(ip) })
  end

  def self.allow_private? = Seuil.config.dig(:webhooks, :allow_private) == true

  def self.allowed_hosts = Seuil.config.dig(:webhooks, :allowed_hosts).to_s.split(",").map { |h| h.strip.downcase }.reject(&:empty?)

  # La résolution DNS ne se coupe qu'en test : jamais en production (G5 du 13/11).
  def self.check_dns? = Rails.env.production? || Seuil.config.dig(:webhooks, :check_dns) != false

  def uri = URI(url)

  def subscribed?(event) = active && events.include?(event)

  private

  def url_allowed
    parsed = URI(url.to_s)
    insecure = Seuil.config.dig(:webhooks, :allow_http) == true
    unless (parsed.scheme == "https" || (insecure && parsed.scheme == "http")) && parsed.host.present? && parsed.userinfo.nil?
      return errors.add(:url, :invalid)
    end

    allowed = self.class.allowed_hosts
    errors.add(:url, :invalid) if allowed.any? && !allowed.include?(parsed.host.downcase)
    errors.add(:url, :invalid) if self.class.check_dns? && self.class.safe_addresses(parsed).empty?
  rescue URI::InvalidURIError
    errors.add(:url, :invalid)
  end
end
