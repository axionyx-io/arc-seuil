# frozen_string_literal: true

# Export programmé des statistiques (STA-06) : hebdomadaire (les 7 jours précédents, chaque lundi) ou mensuel (le mois
# précédent, le 1er), pour un site ou toute l'entité ; destinataire = l'administrateur qui l'a programmé, tant qu'il
# garde stats.read dans l'entité.
class ScheduledExport < ApplicationRecord
  include TenantScoped
  include HasPublicId

  FREQUENCIES = %w[weekly monthly].freeze
  MAX_PER_USER = 5

  belongs_to :user
  belongs_to :site, optional: true
  belongs_to :last_notification, class_name: "Notification", optional: true
  has_many :export_links, dependent: :delete_all

  validates :frequency, inclusion: { in: FREQUENCIES }
  validate { errors.add(:site, :invalid) if site && !site.served_by?(tenant) }

  UNDELIVERED = %w[failed bounced].freeze
  ATTEMPTS_MAX = 3

  # Dernière période complète à la date `today` (semaine du lundi au dimanche, ou mois civil), ou nil si elle est déjà
  # partie : on compare la fin de la période envoyée, jamais l'heure de l'envoi (un rattrapage ne renvoie rien). Une
  # période dont l'e-mail a définitivement échoué redevient due (revue 35), trois envois au plus (revue 6252665).
  def due_period(today)
    from, to = last_period(today)
    if last_period_to && last_period_to >= to
      return nil unless UNDELIVERED.include?(last_notification&.status) && period_attempts < ATTEMPTS_MAX
    end

    [ from, to ]
  end

  # Dernière période complète à la date `today`, qu'elle soit partie ou non.
  def last_period(today)
    frequency == "weekly" ? [ today.beginning_of_week - 7, today.beginning_of_week - 1 ] : [ today.prev_month.beginning_of_month, today.prev_month.end_of_month ]
  end
end
