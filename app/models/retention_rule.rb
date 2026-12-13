# frozen_string_literal: true

# Durée de conservation par type de donnée et par entité (ADM-12, RGPD-01). Valeurs proposées par le
# CDC : visites 12 mois, photos 30 jours, signatures 3 ans, liste de surveillance revue chaque année ; colis remis ou
# rendus (OPT-01) : 90 jours après leur clôture, proposé par Arc Seuil (à valider par l'entité, comme les autres) ;
# présence des employés (OPT-02, donnée RH) : fin de la journée du site + 1 jour, À VALIDER AVEC LES RH (1 à 31).
class RetentionRule < ApplicationRecord
  include TenantScoped

  DEFAULTS = { "visits" => 365, "photos" => 30, "signatures" => 3 * 365, "watchlist" => 365, "audit" => 5 * 365, "parcels" => 90, "employee_presence" => 1 }.freeze
  DATA_TYPES = DEFAULTS.keys.freeze
  # Bornes en jours (ADM-12) ; ce que fait chaque règle : purge (visites, photos), revue (liste de surveillance), ou
  # conservation sans purge tant que l'ADR-0025 n'est pas acceptée (signatures, journal d'audit en ajout seul).
  BOUNDS = { "visits" => 30..3650, "photos" => 1..365, "signatures" => 365..3650, "watchlist" => 30..730, "audit" => 365..3650, "parcels" => 7..730, "employee_presence" => 1..31 }.freeze
  EFFECT = { "visits" => "purge", "photos" => "purge", "signatures" => "kept", "watchlist" => "review", "audit" => "kept", "parcels" => "purge", "employee_presence" => "purge" }.freeze

  validates :data_type, inclusion: { in: DATA_TYPES }, uniqueness: { scope: :tenant_id }
  validates :days, numericality: { only_integer: true, greater_than: 0 }
  validate { errors.add(:days, :inclusion) if BOUNDS[data_type] && days && !BOUNDS[data_type].cover?(days) }

  def self.install_defaults!(tenant)
    ActsAsTenant.with_tenant(tenant) do
      DEFAULTS.map { |type, days| find_or_create_by!(data_type: type) { |rule| rule.days = days } }
    end
  end
end
