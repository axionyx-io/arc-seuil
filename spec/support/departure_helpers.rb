# frozen_string_literal: true

# Départ, comme à la borne (jeton de sortie du récapitulatif, KioskDeparture, KIO-07), de chaque passage encore ouvert sur
# le site. Depuis la règle « un seul passage ouvert par personne et par site » (URG-01/REC-05, fusion lot4/fix2-m4), une
# spec qui fait revenir la même personne la fait d'abord partir : sinon la seconde arrivée est refusée (409
# already_present), comme dans la réalité.
module DepartureHelpers
  def leave_open_check_ins!(tenant, site)
    ActsAsTenant.with_tenant(tenant) do
      CheckIn.where(site: site, left_at: nil).find_each do |check_in|
        KioskDeparture.new(site: site, tenant: tenant, token: QrToken.departure(check_in)).leave!
      end
    end
  end
end

RSpec.configure do |config|
  config.include DepartureHelpers, type: :system
  config.include DepartureHelpers, type: :request
end
