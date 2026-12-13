# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Pages publiques /visit/:token (SECU-09)" do
  let(:acme) { create(:tenant, :acme) }
  let(:visit) { with_tenant(acme) { create(:visit, purpose: "Audit confidentiel") } }

  it "sert la coquille pour un lien valide avec un contexte minimal (NOT-04) et l'entité du lien" do
    _, token = with_tenant(acme) { VisitLink.issue!(visit: visit, purpose: "sign") }
    get "/visit/#{token}"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Acme SA").and include("sign")
    expect(response.body).not_to include("Audit confidentiel")
  end

  it "répond 410 pour un lien altéré, expiré ou révoqué" do
    link, token = with_tenant(acme) { VisitLink.issue!(visit: visit, purpose: "cancel", ttl: 1.hour) }
    get "/visit/#{token}x"
    expect(response).to have_http_status(:gone)
    expect(response.body).to include("Lien expiré")
    travel_to(2.hours.from_now) do
      get "/visit/#{token}"
      expect(response).to have_http_status(:gone)
    end
    with_tenant(acme) { link.revoke! }
    get "/visit/#{token}"
    expect(response).to have_http_status(:gone)
  end
end
