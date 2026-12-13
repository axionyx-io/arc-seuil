# frozen_string_literal: true

# Identifiant Wi-Fi invité valable pour la durée de la visite (NOT-03, INT-04). Mot de passe chiffré, jamais
# journalisé ; remis par e-mail (delivery « email ») ou affiché à l'écran du kiosque ou de la réception pour un
# visiteur sans adresse (« screen », Q-L2-4) ; supprimé 24 h après la fin de validité (WifiPurgeJob).
class WifiCredential < ApplicationRecord
  include TenantScoped

  DELIVERIES = %w[email sms screen].freeze
  AUTHS = %w[wpa voucher].freeze

  encrypts :password

  belongs_to :check_in

  validates :ssid, :username, :valid_from, :valid_until, presence: true
  validates :delivery, inclusion: { in: DELIVERIES }, allow_nil: true
  validates :auth, inclusion: { in: AUTHS }
  validate { errors.add(:valid_until, :invalid) if valid_from && valid_until && valid_until <= valid_from }

  scope :usable, -> { where(revoked_at: nil).where("valid_until > ?", Time.current) }

  # Charge utile du QR code au format WIFI: (INT-04) ; caractères spéciaux échappés (\ ; , : "). Bon d'accès : réseau
  # ouvert (« nopass »), le code se saisit ensuite sur le portail du contrôleur.
  def qr_payload
    return "WIFI:T:nopass;S:#{escape(ssid)};;" if voucher?

    "WIFI:T:WPA;S:#{escape(ssid)};P:#{escape(password)};;"
  end

  def voucher? = auth == "voucher"

  def usable?
    revoked_at.nil? && valid_until.future?
  end

  private

  def escape(value)
    value.to_s.gsub(/([\\;,:"])/) { "\\#{Regexp.last_match(1)}" }
  end
end
