# frozen_string_literal: true

# Collaborateur. Source `ldap` : synchronisé depuis l'annuaire (ad_guid), authentifié par bind LDAP.
# Source `local` : compte de secours (SECU-03) avec mot de passe bcrypt et TOTP obligatoire.
# Source `sso` : connexion unique OIDC ou SAML d'UNE entité (INT-09), identité = (fournisseur, émetteur, sujet) dans sso_identities ;
# jamais rattachée à un compte d'annuaire ou local par son login.
class User < ApplicationRecord
  include HasPublicId

  SOURCES = %w[ldap local sso].freeze
  # Verrouillage durable du compte local de secours (SECU-08, décision d'Axionyx du 16/11 19h06) : 10 échecs consécutifs,
  # mot de passe ou TOTP ; levé par un administrateur de l'entité ou par la console (seuil:unlock). Compte de l'annuaire
  # (2FA tous comptes, ajout Axionyx 27/11) : seuls les échecs du SECOND facteur comptent (le mot de passe reste à la
  # politique de l'annuaire), et le verrou ne vaut que tant qu'une de ses entités exige la double authentification
  # (Authentication::Login) ; jamais un compte de la connexion unique, dont le second facteur est celui du fournisseur.
  LOCK_AFTER = 10
  # Décision Axionyx du 27/11 15h0x (ADR-0029) : un compte de l'annuaire n'est JAMAIS verrouillé durablement par Seuil
  # (la sécurité doit pouvoir se connecter pendant une évacuation) ; LOCK_AFTER codes faux = suspension temporaire, même
  # durée que la limite du mot de passe (config login.lock_period_minutes) ; levée seule ou plus tôt par un administrateur.
  DIRECTORY_SUSPENSION = Seuil.config.dig(:login, :lock_period_minutes).to_i.minutes

  encrypts :phone
  encrypts :otp_secret
  encrypts :otp_backup_codes

  has_secure_password validations: false

  belongs_to :manager, class_name: "User", optional: true
  has_many :role_assignments, dependent: :destroy
  has_many :sessions, dependent: :destroy

  validates :login, presence: true, uniqueness: { case_sensitive: false }, length: { maximum: 120 }
  validates :name, presence: true, length: { maximum: 200 }
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :source, inclusion: { in: SOURCES }
  validates :ad_guid, uniqueness: true, allow_nil: true
  validates :password, length: { minimum: 12 }, allow_nil: true, if: :local?
  validate :local_account_requirements

  scope :active, -> { where(active: true) }

  normalizes :login, with: ->(login) { login.to_s.strip.downcase }
  normalizes :email, with: ->(email) { email.to_s.strip.downcase.presence }

  def local?
    source == "local"
  end

  def ldap?
    source == "ldap"
  end

  def sso?
    source == "sso"
  end

  def otp_enabled?
    otp_enabled_at.present? && otp_secret.present?
  end

  # Compte local : verrou durable (SECU-08). Compte de l'annuaire : suspension tant qu'elle n'a pas expiré.
  def locked?
    return false if locked_at.blank? || !lockable?

    local? || locked_at > DIRECTORY_SUSPENSION.ago
  end

  # Compte de l'annuaire dont une entité au moins exige la double authentification (le plus strict l'emporte) : TOTP
  # imposé après le mot de passe. Jamais un compte de la connexion unique ni le compte local (toujours en TOTP).
  def two_factor_required?
    ldap? && CrossTenant::Authentication.two_factor_required?(self)
  end

  # Un échec de plus, sous verrou de ligne (deux échecs simultanés comptent deux) ; vrai si c'est lui qui verrouille.
  def register_failed_login!
    return false unless lockable?

    with_lock do
      # Suspension d'un compte de l'annuaire expirée : nouveau décompte (jamais un verrou qui s'allonge seul).
      update_columns(failed_logins: 0, locked_at: nil) if locked_at.present? && !locked? # rubocop:disable Rails/SkipsModelValidations
      was_locked = locked_at.present?
      count = failed_logins + 1
      update_columns(failed_logins: count, locked_at: locked_at || (Time.current if count >= LOCK_AFTER)) # rubocop:disable Rails/SkipsModelValidations
      !was_locked && locked_at.present?
    end
  end

  def reset_failed_logins!
    update_columns(failed_logins: 0) if failed_logins.positive? # rubocop:disable Rails/SkipsModelValidations
    update_columns(locked_at: nil) if locked_at.present? && !locked? # rubocop:disable Rails/SkipsModelValidations
  end

  def unlock!
    update_columns(failed_logins: 0, locked_at: nil) # rubocop:disable Rails/SkipsModelValidations
  end

  private

  def lockable? = local? || two_factor_required?

  def local_account_requirements
    return unless local?

    errors.add(:password_digest, :blank) if password_digest.blank?
    errors.add(:ad_guid, :present) if ad_guid.present?
  end
end
