# frozen_string_literal: true

# Lien signé envoyé au visiteur (signature à l'avance, questionnaire, annulation) : usage limité,
# expiration, révocation (SECU-09, ADR-0019). Le jeton transmis est signé par Rails (message_verifier)
# ET retrouvé par empreinte en base ; le clair n'est jamais stocké.
class VisitLink < ApplicationRecord
  include TenantScoped
  include TokenDigestable

  # « sms » : le visiteur donne ou retire lui-même son accord pour le rappel et l'accès Wi-Fi par SMS (NOT-07).
  PURPOSES = %w[sign questionnaire cancel sms].freeze
  DEFAULT_TTL = 14.days

  # Jeton signé de l'URL, gardé CHIFFRÉ seulement tant que le lien sert (décision d'Axionyx du
  # 28/11) : la fiche de visite redonne le lien en cours (« Copier », « Ouvrir ») sans le révoquer. Effacé à la
  # révocation, au dernier usage, et par VisitLinkTokenSweepJob (échéance, fin de la visite, visite plus attendue) ;
  # supprimé avec la ligne (purge, effacement de la personne). Jamais journalisé ni affiché ailleurs.
  encrypts :url_token

  belongs_to :visit
  belongs_to :visitor, optional: true

  validates :purpose, inclusion: { in: PURPOSES }
  validates :uses_left, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :expires_at, presence: true

  # Émet un lien : retourne [visit_link, jeton signé à placer dans l'URL /visit/:token]. `keep` : jeton gardé chiffré
  # pour être redonné depuis la fiche de visite tant que le lien sert (VisitorLinks).
  def self.issue!(visit:, purpose:, visitor: nil, uses: 1, ttl: DEFAULT_TTL, keep: false)
    raw = generate_token
    expires_at = ttl.from_now
    signed = verifier.generate(raw, purpose: "visit_link", expires_at: expires_at)
    link = create!(visit: visit, visitor: visitor, purpose: purpose, uses_left: uses, expires_at: expires_at,
                   token_digest: digest_token(raw), url_token: keep ? signed : nil)
    [ link, signed ]
  end

  # Lien en cours de ce visiteur pour cette finalité, dont le jeton est encore gardé : le plus récent, encore utilisable.
  def self.reusable(visit, visitor, purpose)
    link = live(visit, visitor, purpose).where.not(url_token: nil).order(id: :desc).first
    link if link&.visit_open?
  end

  # Liens encore utilisables (révocation, échéance, usages), gardés ou non.
  def self.live(visit, visitor, purpose)
    where(visit: visit, visitor: visitor, purpose: purpose, revoked_at: nil).where(expires_at: Time.current..).where("uses_left > 0")
  end

  # Jetons qui ne servent plus (VisitLinkTokenSweepJob) : échéance passée, révoqués, usages épuisés, visite finie ou plus
  # attendue. Rend le nombre de jetons effacés.
  def self.forget_spent_tokens!(now: Time.current)
    kept = where.not(url_token: nil)
    spent = kept.where(expires_at: ...now).or(kept.where.not(revoked_at: nil)).or(kept.where(uses_left: 0)).pluck(:id)
    ended = kept.joins(:visit).where.not(visits: { status: "expected" })
                .or(kept.joins(:visit).where("DATE_ADD(visits.scheduled_at, INTERVAL visits.duration_min MINUTE) <= ?", now)).pluck(:id)
    where(id: spent | ended).update_all(url_token: nil, updated_at: now) # rubocop:disable Rails/SkipsModelValidations
  end

  # Vérifie la signature, puis retrouve le lien par empreinte, toutes entités confondues (le tenant
  # n'est connu qu'après). Retourne nil si signature invalide, expiré, révoqué ou épuisé.
  def self.redeem(signed_token)
    raw = verifier.verified(signed_token.to_s, purpose: "visit_link")
    return nil if raw.nil?

    link = CrossTenant::Authentication.visit_link(raw)
    return nil unless link&.usable?

    # Sous la portée de l'entité du lien : la visite doit être encore attendue et la participation du visiteur non
    # annulée (relecture b16).
    ActsAsTenant.with_tenant(link.tenant) { link if link.visit_open? }
  end

  def visit_open?
    return false unless visit.status == "expected"
    return true if visitor_id.nil?

    visit.visit_visitors.where(visitor_id: visitor_id).where.not(status: "cancelled").exists?
  end

  # Révoque les liens encore actifs d'une visite (annulation, VIS-06/VIS-08) ou d'un seul visiteur (retrait).
  def self.revoke_for!(visit, visitor: nil)
    scope = where(visit: visit, revoked_at: nil)
    scope = scope.where(visitor: visitor) if visitor
    scope.find_each(&:revoke!)
  end

  def self.verifier
    Rails.application.message_verifier(:visit_link)
  end

  def usable?
    revoked_at.nil? && expires_at.future? && uses_left.positive?
  end

  def consume!
    with_lock do
      raise ActiveRecord::RecordInvalid, self unless usable? && visit_open?

      left = uses_left - 1
      update!(uses_left: left, used_at: Time.current, url_token: left.zero? ? nil : url_token) # dernier usage : jeton oublié
    end
  end

  # `reason` : « replaced » quand un lien plus récent de même finalité le remplace (VisitorLinks.issue!) ; nulle sinon.
  def revoke!(reason: nil)
    update!(revoked_at: Time.current, url_token: nil, revoked_reason: reason)
  end

  REPLACED = "replaced"

  # Lien révoqué PARCE QU'UN PLUS RÉCENT de même finalité l'a remplacé (CI finale du 28/11) : signature valide (le
  # porteur a bien le jeton), lien retrouvé par empreinte, raison « replaced » enregistrée à la révocation. Rend le lien,
  # ou nil (page habituelle) : jeton inconnu, signature échue, autre raison, ligne d'avant sans raison.
  def self.replaced(signed_token)
    raw = verifier.verified(signed_token.to_s, purpose: "visit_link")
    return nil if raw.nil?

    link = CrossTenant::Authentication.visit_link(raw)
    link if link&.revoked_reason == REPLACED
  end
end
