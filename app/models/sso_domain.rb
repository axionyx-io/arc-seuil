# frozen_string_literal: true

require "resolv"

# Domaine de connexion d'un fournisseur OIDC (INT-09). Unique sur toute l'installation (index unique) et PROUVÉ avant de
# servir : sans cette preuve, l'administrateur d'une entité pourrait annoncer le domaine d'une autre et créer, par son
# propre fournisseur, des comptes portant les logins de celle-ci (préemption d'un login d'annuaire).
# Preuve : enregistrement DNS TXT `_arc-seuil.<domaine>` = `arc-seuil-verification=<jeton>` (jeton propre à l'entité et au
# domaine, HMAC) ; ou, pour un intranet sans DNS public, l'opérateur de l'installation
# (`bin/rails "seuil:sso:verify_domain[<slug de l'entité>,<domaine>]"`). Toute preuve est journalisée (sso.domain_verified).
class SsoDomain < ApplicationRecord
  include TenantScoped
  include HasPublicId

  FORMAT = /\A(?=.{4,253}\z)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/
  TXT_PREFIX = "_arc-seuil"
  MAX_PER_PROVIDER = 10

  belongs_to :sso_provider

  normalizes :domain, with: ->(domain) { domain.to_s.strip.downcase.delete_suffix(".") }

  validates :domain, presence: true, format: { with: FORMAT }, uniqueness: true
  validate { errors.add(:base, :too_many) if new_record? && sso_provider && sso_provider.domains.count >= MAX_PER_PROVIDER }
  validate { errors.add(:sso_provider, :invalid) if sso_provider && sso_provider.tenant_id != tenant_id }

  scope :verified, -> { where.not(verified_at: nil) }

  def verified? = verified_at.present?

  def txt_name = "#{TXT_PREFIX}.#{domain}"

  def challenge
    digest = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key("seuil:sso:domain", 32), "#{tenant.public_id}\n#{domain}")
    "arc-seuil-verification=#{digest.first(32)}"
  end

  # Lit l'enregistrement TXT (délai borné) ; vrai si la preuve y figure.
  def dns_proof?
    resolver = Resolv::DNS.new
    resolver.timeouts = 3
    records = resolver.getresources(txt_name, Resolv::DNS::Resource::IN::TXT).map { |r| r.strings.join }
    records.any? { |value| ActiveSupport::SecurityUtils.secure_compare(value.strip, challenge) }
  rescue Resolv::ResolvError, Resolv::ResolvTimeout, SocketError, IOError, SystemCallError
    false
  ensure
    resolver&.close
  end

  def verify!(by:, actor: Current.actor)
    update!(verified_at: Time.current, verified_by: by)
    Seuil::Audit.record("sso.domain_verified", actor: actor, subject: sso_provider, after: { "domain" => domain, "by" => by })
    SsoChangeAlert.deliver("domain_verified", tenant: sso_provider.tenant, domain: domain, actor: actor)
  end
end
