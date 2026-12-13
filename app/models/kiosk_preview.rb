# frozen_string_literal: true

# Jeton d'aperçu du parcours kiosque (ADM-08) : un administrateur ouvre le kiosque d'un site pour un type de
# visiteur, sans tablette activée et sans créer de visite. Jeton chiffré, Seuil::SealedToken(:kiosk_preview) (signé seulement avant le 28/11),
# lié à l'entité, au site et au type, valable 10 minutes. Le motif d'un refus est distingué pour l'audit
# (invalid, expired, mismatch) mais la réponse reste neutre.
class KioskPreview
  TTL = 10.minutes
  PURPOSE = "kiosk_preview"

  Rejected = Class.new(StandardError) do
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super("aperçu refusé : #{reason}")
    end
  end

  attr_reader :tenant, :site, :visitor_type, :expires_at

  def initialize(tenant:, site:, visitor_type:, expires_at:, design: false)
    @tenant = tenant
    @site = site
    @visitor_type = visitor_type
    @expires_at = expires_at
    @design = design
  end

  # Tablette simulée du Studio (V2-17/18, ADR-0031) : tout le parcours de l'entité sur ce site (aucun type imposé),
  # rendue dans l'iframe du back-office (/kiosk/design/:token). Mêmes garanties que l'aperçu : aucune écriture.
  def design?
    @design
  end

  # Clé propre (Seuil::SealedToken :kiosk_design) : un jeton d'aperçu n'ouvre jamais la page encadrable
  # (/kiosk/design), un jeton design jamais la page d'aperçu (/kiosk/preview). En en-tête X-Seuil-Preview, le jeton
  # design ouvre en revanche les actions d'aperçu du parcours : c'est « Jouer » dans le Studio, en lecture seule
  # (écritures annulées comme ADM-08).
  DESIGN = :kiosk_design

  def self.issue_design(tenant:, site:)
    expires_at = TTL.from_now
    payload = { "t" => tenant.public_id, "s" => site.public_id, "exp" => expires_at.to_i }
    [ Seuil::SealedToken.generate(DESIGN, payload, purpose: PURPOSE), expires_at ]
  end

  def self.issue(tenant:, site:, visitor_type:)
    expires_at = TTL.from_now
    payload = { "t" => tenant.public_id, "s" => site.public_id, "v" => visitor_type.public_id, "exp" => expires_at.to_i }
    [ Seuil::SealedToken.generate(:kiosk_preview, payload, purpose: PURPOSE), expires_at ]
  end

  # Vérifie la signature, l'échéance, puis la cohérence entité / site / type ; lève Rejected sinon.
  def self.verify!(token)
    payload = Seuil::SealedToken.read(:kiosk_preview, token, purpose: PURPOSE)
    design = payload.nil? && (payload = Seuil::SealedToken.read(DESIGN, token, purpose: PURPOSE)).present?
    raise Rejected, "invalid" unless payload.is_a?(Hash) && payload.values_at("t", "s", "exp").all? && (design || payload["v"])
    raise Rejected, "expired" if Time.zone.at(payload["exp"].to_i).past?

    tenant = Tenant.active.find_by(public_id: payload["t"])
    site = Site.find_by(public_id: payload["s"])
    raise Rejected, "mismatch" if tenant.nil? || site.nil? || !site.served_by?(tenant)

    expires_at = Time.zone.at(payload["exp"].to_i)
    return new(tenant: tenant, site: site, visitor_type: nil, expires_at: expires_at, design: true) if design

    visitor_type = ActsAsTenant.with_tenant(tenant) { VisitorType.find_by(public_id: payload["v"]) }
    raise Rejected, "mismatch" if visitor_type.nil?

    new(tenant: tenant, site: site, visitor_type: visitor_type, expires_at: expires_at)
  end
end
