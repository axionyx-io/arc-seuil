# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : arrivée d'un visiteur récurrent avec le QR de son invitation (VIS-06, KIO-03)" do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  it "enregistre l'arrivée sur l'occurrence du jour, pas sur la première visite de la série" do
    parent, token = travel_to(Time.zone.parse("2026-10-05 07:00")) do
      with_tenant(acme) do
        rule, = VisitRecurrence.parse({ freq: "daily", until: "2026-10-09" }, Time.current.change(hour: 10))
        visit = create(:visit, site: site, scheduled_at: Time.current.change(hour: 8), recurrence: rule)
        vv = create(:visit_visitor, visit: visit)
        VisitRecurrence.extend!(visit)
        [ visit, QrToken.arrival(vv, origin: "invitation") ]
      end
    end
    travel_to(Time.zone.parse("2026-10-07 07:30")) do
      post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
      expect(response).to have_http_status(:created)
      with_tenant(acme) do
        arrived = Visit.where(status: "arrived").sole
        expect([ arrived.recurrence_parent_id, arrived.scheduled_at.to_date ]).to eq([ parent.id, Date.new(2026, 10, 7) ])
        expect(parent.reload.status).to eq("expected")
      end
    end
  end
end
