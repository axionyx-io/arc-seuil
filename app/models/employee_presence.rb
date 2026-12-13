# frozen_string_literal: true

# Présence d'un employé sur un site (OPT-02, CDC §5.9 l. 550) : arrivée et départ pointés au kiosque (QR personnel) ou
# depuis le back-office, pour compléter la liste d'urgence et l'appel nominal. Donnée RH : jamais journalisée au
# pointage (le journal d'audit est gardé des années), purgée selon la règle « employee_presence » (fin de journée +
# N jours, RetentionPurge). Sécurité des personnes (G5 du 13/11 21h54) : une présence OUVERTE compte pendant 24 heures
# glissantes depuis l'arrivée, minuit ne fait sortir personne (employé de nuit arrivé à 22 h, évacuation à 2 h) ; la
# purge ne supprime jamais une présence ouverte de moins de 48 heures.
class EmployeePresence < ApplicationRecord
  include TenantScoped
  include HasPublicId

  ORIGINS = %w[kiosk app].freeze
  # Une présence ouverte compte sur la liste d'urgence pendant ce délai après l'arrivée (dans le doute, sur la liste).
  OPEN_WINDOW = 24.hours
  # La purge ne supprime jamais une présence ouverte plus récente que ce délai.
  PURGE_OPEN_GRACE = 48.hours

  belongs_to :site
  belongs_to :user

  validates :arrived_at, presence: true
  validates :origin, inclusion: { in: ORIGINS }

  scope :open, -> { where(left_at: nil) }

  # Présences d'un site qui comptent à `at` : arrivées dans les 24 heures qui précèdent (minuit ne compte pas).
  def self.counting(site, at = Time.current)
    where(site: site, arrived_at: (at - OPEN_WINDOW)..at)
  end
end
