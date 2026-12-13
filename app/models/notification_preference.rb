# frozen_string_literal: true

# Préférences de notification d'un collaborateur dans une entité (NOT-05) : canaux de l'avis d'arrivée de ses visiteurs
# (e-mail ; Teams, NOT-06, quand l'intégration est reliée, INT-10) et délégation à un assistant. L'assistant est un collaborateur
# actif de la MÊME entité ; il reçoit les avis de l'hôte et voit, prépare et modifie les visites de l'hôte, rien de plus
# (aucune autre permission ne s'en déduit). Un seul assistant par hôte, révocable à tout moment, journalisé.
class NotificationPreference < ApplicationRecord
  include TenantScoped

  belongs_to :user
  belongs_to :delegate_user, class_name: "User", optional: true

  validates :user_id, uniqueness: { scope: :tenant_id }
  validate :one_channel
  validate :delegate_allowed, if: -> { delegate_user_id.present? && delegate_user_id_changed? }

  def self.for(user) = find_or_initialize_by(user: user)

  # Hôtes de l'entité qui ont délégué à ce collaborateur (identifiants), seulement s'il est actif et ENCORE membre de
  # l'entité courante (User est global : un collaborateur parti de l'entité mais actif ailleurs ne garde rien, G5 du 13/11).
  # Symétrique pour l'HÔTE (revue NOT-05 du 13/11) : un hôte parti de l'entité, même actif ailleurs, ne délègue plus
  # rien ; ses visites ne se lisent plus et aucune visite ne se prépare plus pour lui par ce chemin.
  def self.delegator_ids(user)
    return [] unless member?(user)

    where(delegate_user_id: user.id).joins(:user).merge(User.active)
                                    .where(user_id: RoleAssignment.select(:user_id)).pluck(:user_id)
  end

  # Collaborateur actif ayant AUJOURD'HUI un rôle dans l'entité courante (RoleAssignment est scopé par entité).
  def self.member?(user)
    user.present? && user.active && RoleAssignment.exists?(user_id: user.id)
  end

  # Adresses de l'avis d'arrivée (et de dépassement, REC-09) d'un visiteur de cet hôte : l'hôte (s'il garde l'e-mail) et
  # son assistant actif ; l'un comme l'autre seulement s'il est ENCORE membre de l'entité (revues sécurité ed7b880 et
  # 1487bf9, LOW : un hôte parti, même actif ailleurs, ne reçoit plus d'avis ; comme pour Teams et les colis).
  def self.arrival_emails(host)
    preference = find_by(user: host)
    emails = []
    # « Teams seul » alors que Teams n'est pas (ou plus) relié : l'hôte reprend l'e-mail (revue 1487bf9, MEDIUM et LOW).
    emails << host.email if member?(host) && host.email.present? && (preference.nil? || preference.email || (preference.teams && !teams_deliverable?))
    delegate = preference&.delegate_user
    emails << delegate.email if member?(delegate) && delegate.email.present?
    emails.uniq
  end

  # Teams joignable pour l'entité courante (relié, jamais une simulation en production).
  def self.teams_deliverable? = Seuil::Adapters.deliverable?(:teams, tenant: ActsAsTenant.current_tenant)

  # Avis d'un colis (OPT-01 ; V2 point 11) : le destinataire (« À ») et son assistant (en copie), chacun seulement s'il est
  # ENCORE membre de l'entité (G5 du 13/11, LOW : un destinataire parti ne reçoit plus les relances) ; nil sinon.
  def self.parcel_recipient_email(user) = (user.email.presence if member?(user))

  def self.parcel_delegate_email(user)
    delegate = find_by(user: user)&.delegate_user
    delegate.email.presence if member?(delegate)
  end

  # Destinataires Teams de l'avis d'arrivée (NOT-06) : l'hôte qui a choisi Teams et son assistant actif qui l'a choisi
  # aussi (chacun selon SA préférence), adresse Microsoft 365 = e-mail de l'annuaire.
  def self.arrival_teams(host)
    return [] unless teams_deliverable?

    preference = find_by(user: host)
    people = []
    # L'hôte aussi doit être membre actuel de l'entité (revue sécurité 1487bf9, LOW-2), comme l'assistant.
    people << host if member?(host) && preference&.teams && host.email.present?
    delegate = preference&.delegate_user
    people << delegate if member?(delegate) && delegate.email.present? && find_by(user: delegate)&.teams
    people.uniq
  end

  private

  # Au moins un canal : l'e-mail, ou Teams (NOT-06, INT-10 ; le contrôleur vérifie que Teams est relié).
  def one_channel
    errors.add(:email, :invalid) unless email || teams
  end

  def delegate_allowed
    delegate = delegate_user
    errors.add(:delegate_user, :invalid) unless self.class.member?(delegate) && delegate.id != user_id
  end
end
