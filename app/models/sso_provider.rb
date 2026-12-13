# frozen_string_literal: true

# Fournisseur de connexion unique d'une entité (INT-09) : Microsoft Entra ID ou tout fournisseur conforme, en OIDC
# (protocole « oidc ») ou en SAML 2.0 (« saml »). Un seul par entité.
#
# OIDC : le secret du client est chiffré et ne ressort jamais (écriture seule). Les métadonnées (document de découverte et
# clés JWKS) sont gardées en base : la dernière version valable sert pendant une panne du fournisseur et n'est remplacée
# que par une version valable (résilience R1) ; OidcMetadataRefreshJob les rafraîchit en tâche de fond. Émetteur : HTTPS
# seulement, sans identifiants ni fragment ; chaque appel sortant passe la garde SSRF des webhooks.
#
# SAML : aucun appel sortant (le navigateur porte la demande et la réponse) ; l'identifiant d'entité, l'adresse SSO
# (HTTPS) et le certificat X.509 de signature du fournisseur d'identité sont réglés à la main (pas de métadonnées lues en
# ligne : rien à mettre en cache, rien à perdre pendant une panne). Certificat RSA ≥ 2048 bits, en cours de validité.
class SsoProvider < ApplicationRecord
  include TenantScoped
  include HasPublicId

  PROTOCOLS = %w[oidc saml].freeze
  GROUPS_CLAIMS = %w[groups roles].freeze
  # Revendications Entra ID par défaut (jeton SAML d'une application d'entreprise).
  SAML_GROUPS_DEFAULT = "http://schemas.microsoft.com/ws/2008/06/identity/claims/groups"
  SAML_LOGIN_DEFAULT = "http://schemas.xmlsoap.org/ws/2005/05/identity/claims/name"
  MIN_RSA_BITS = 2048

  encrypts :client_secret

  has_many :domains, class_name: "SsoDomain", dependent: :destroy
  has_many :identities, class_name: "SsoIdentity", dependent: :destroy

  normalizes :issuer, with: ->(issuer) { issuer.to_s.strip.delete_suffix("/").presence }
  normalizes :client_id, with: ->(id) { id.to_s.strip.presence }
  normalizes :saml_idp_entity_id, :saml_idp_sso_url, :saml_groups_attribute, :saml_login_attribute,
             with: ->(value) { value.to_s.strip.presence }

  validates :tenant_id, uniqueness: true
  validates :protocol, inclusion: { in: PROTOCOLS }
  validates :groups_claim, inclusion: { in: GROUPS_CLAIMS }
  with_options if: :oidc? do
    validates :issuer, presence: true, length: { maximum: 500 }
    validates :client_id, presence: true, length: { maximum: 200 }
  end
  validates :client_secret, presence: true, if: -> { oidc? && enabled? }
  with_options if: :saml? do
    validates :saml_idp_entity_id, presence: true, length: { maximum: 500 }
    validates :saml_idp_sso_url, presence: true, length: { maximum: 500 }
    validates :saml_idp_certificate, presence: true
    validates :saml_groups_attribute, :saml_login_attribute, length: { maximum: 255 }
  end
  validate :issuer_allowed, if: :oidc?
  validate :saml_settings_allowed, if: :saml?

  before_save :reset_metadata_if_changed

  scope :enabled, -> { where(enabled: true) }

  def self.allow_private? = Seuil.config.dig(:sso, :allow_private) == true

  # URL HTTPS acceptable (émetteur, découverte, JWKS, jeton, adresse SSO SAML).
  def self.https_url?(url)
    uri = URI(url.to_s)
    uri.scheme == "https" && uri.host.present? && uri.userinfo.nil? && uri.fragment.nil?
  rescue URI::InvalidURIError
    false
  end

  def oidc? = protocol == "oidc"

  def saml? = protocol == "saml"

  # Identifiant de l'émetteur qui entre dans l'empreinte de l'identité (un autre émetteur = une autre identité).
  def identity_issuer = saml? ? saml_idp_entity_id : issuer

  def metadata? = discovery.is_a?(Hash) && jwks.is_a?(Hash) && Array(jwks["keys"]).any?

  def authorization_endpoint = discovery&.dig("authorization_endpoint")

  def token_endpoint = discovery&.dig("token_endpoint")

  def saml_certificate
    OpenSSL::X509::Certificate.new(saml_idp_certificate.to_s)
  rescue OpenSSL::X509::CertificateError
    nil
  end

  def saml_groups_key = saml_groups_attribute.presence || SAML_GROUPS_DEFAULT

  def saml_login_key = saml_login_attribute.presence || SAML_LOGIN_DEFAULT

  private

  # Toute modification de l'émetteur ou du client invalide les métadonnées : elles appartenaient à l'ancien fournisseur.
  def reset_metadata_if_changed
    return unless will_save_change_to_issuer? || will_save_change_to_client_id? || will_save_change_to_protocol?

    self.discovery = nil
    self.jwks = nil
    self.metadata_fetched_at = nil
  end

  def issuer_allowed
    errors.add(:issuer, :invalid) unless self.class.https_url?(issuer)
  end

  def saml_settings_allowed
    errors.add(:saml_idp_sso_url, :invalid) unless self.class.https_url?(saml_idp_sso_url)
    return if saml_idp_certificate.blank?

    cert = saml_certificate
    key = cert&.public_key
    usable = key.is_a?(OpenSSL::PKey::RSA) && key.n.num_bits >= MIN_RSA_BITS && cert.not_after > Time.current
    errors.add(:saml_idp_certificate, :invalid) unless usable
  end
end
