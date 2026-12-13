# frozen_string_literal: true

# Agrégat quotidien des visites d'une entité (STA-01 à 04) : par jour (fuseau du site), site, type de visiteur et hôte.
# Aucune donnée de visiteur : des comptes seulement. Conservé après la purge des visites (RGPD-02).
class DailyStat < ApplicationRecord
  include TenantScoped

  belongs_to :site
  belongs_to :visitor_type
  belongs_to :host_user, class_name: "User"

  COUNTERS = %w[visits cancelled no_shows arrivals announced_arrivals kiosk_arrivals desk_arrivals policy_required policy_signed
                stay_minutes stays].freeze
  HOURS = 24
end
