# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-08 (rapport à la réception du départ automatique), REC-01 (registre). Le registre du jour
# annonce les départs automatiques de la veille ; chaque départ automatique est marqué comme tel.
RSpec.describe "Registre : départs automatiques (REC-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme ], auto_checkout_at: "20:00") }

  before { map_groups!(acme) }

  it "annonce le matin les départs automatiques de la veille et les marque au registre de la veille" do
    yesterday = zone.local(2026, 11, 11, 15, 0)
    with_tenant(acme) do
      visit = create(:visit, site: hall, status: "arrived", scheduled_at: yesterday)
      visitor = create(:visitor)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: yesterday)
      AutoCheckout.run!(now: zone.local(2026, 11, 11, 20, 5))
    end
    travel_to(zone.local(2026, 11, 12, 8, 0)) do
      sign_in("a.martin")
      get "/app/registry", params: { site: hall.public_id }, as: :json
      expect(response.parsed_body["auto_departures_yesterday"]).to eq(1)
      get "/app/registry", params: { site: hall.public_id, date: "2026-11-11" }, as: :json
      expect(response.parsed_body["auto_departures_yesterday"]).to eq(0) # bandeau : registre du jour seulement
      expect(response.parsed_body["rows"].map { |row| row["departure_origin"] }).to eq([ "auto" ])
    end
  end
end
