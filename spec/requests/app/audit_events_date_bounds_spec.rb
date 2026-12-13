# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10, SECU-07 (audit neutre du 26/11 : une année à 6 chiffres dans le filtre du journal
# provoquait une erreur 500, quatre fois, et un bandeau d'erreur). Une date hors des bornes de la base est refusée
# proprement (422, message lisible), jamais envoyée à MySQL.
RSpec.describe "Journal d'audit : dates hors bornes du filtre", :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  it "répond 422 avec un message lisible pour une année à 6 chiffres ou avant 1000, et filtre une date normale" do
    [ { from: "202611-01-01" }, { to: "202611-12-31" }, { from: "0999-01-01" } ].each do |period|
      get "/app/audit_events", params: period, as: :json
      expect(response).to have_http_status(:unprocessable_content), period.inspect
      expect(response.parsed_body["details"]).to eq([ I18n.t("audit_events.invalid_date") ])
    end
    get "/app/audit_events", params: { from: "2026-11-01" }, as: :json
    expect(response).to have_http_status(:ok)
  end
end
