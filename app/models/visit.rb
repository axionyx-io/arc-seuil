# frozen_string_literal: true

# La visite : un ou plusieurs visiteurs, un hôte, un site, un type, une entité (CDC §9, VIS-01…09).
class Visit < ApplicationRecord
  include TenantScoped
  include HasPublicId

  # « pending_approval » : en attente de l'approbation d'un responsable (VIS-16), ni invitée ni attendue au kiosque.
  STATUSES = %w[pending_approval expected arrived left cancelled no_show].freeze

  encrypts :purpose

  belongs_to :site
  belongs_to :approved_by, class_name: "User", optional: true # VIS-16
  belongs_to :host_user, class_name: "User"
  belongs_to :visitor_type
  belongs_to :recurrence_parent, class_name: "Visit", optional: true
  belongs_to :created_by, class_name: "User", optional: true
  has_many :visit_visitors, dependent: :destroy
  has_many :visitors, through: :visit_visitors
  has_many :check_ins, dependent: :destroy
  has_many :tasks, dependent: :destroy
  has_many :visit_links, dependent: :destroy
  has_many :notifications, dependent: :nullify

  validates :scheduled_at, presence: true
  validates :duration_min, numericality: { greater_than: 0, less_than_or_equal_to: 24 * 60 }
  validates :participants_count, numericality: { greater_than: 0 }
  validates :status, inclusion: { in: STATUSES }
  validate :site_serves_tenant

  scope :on_day, ->(date, zone) { where(scheduled_at: date.in_time_zone(zone).all_day) }
  scope :expected, -> { where(status: "expected") }

  def ends_at
    scheduled_at + duration_min.minutes
  end

  # « En retard » (point 21, 27/11) : attendue, plage prévue (heure + durée) finie, à l'heure du SERVEUR. Pur affichage :
  # la visite reste « expected » jusqu'au soir puis devient « no_show » (REC-01, NoShows), rien n'est écrit.
  def self.late?(status, scheduled_at, duration_min, now: Time.current)
    status == "expected" && scheduled_at.present? && scheduled_at + duration_min.to_i.minutes <= now
  end

  def late?(now: Time.current) = self.class.late?(status, scheduled_at, duration_min, now: now)

  # Visite pré-annoncée (VisitBooking, et ses occurrences de série qui en héritent) : elle a un créateur. Une visite
  # sans rendez-vous (ArrivalRecorder.walk_in!, kiosque ou accueil) n'en a pas ; ses 60 minutes sont une valeur
  # technique, jamais une heure prévue (même règle que les statistiques, « announced_arrivals »).
  def announced? = created_by_id.present?

  # Visite signée gardée après la purge (RGPD-02, ADR-0025 A.2) : plus aucun nom affiché (visiteur, entreprise, hôte).
  def anonymized? = anonymized_at.present?

  private

  # Le site est global : la visite ne peut viser qu'un site rattaché à son entité (ADM-02).
  def site_serves_tenant
    return if site.nil? || tenant_id.nil? || site.site_tenants.exists?(tenant_id: tenant_id)

    errors.add(:site, :not_served)
  end
end
