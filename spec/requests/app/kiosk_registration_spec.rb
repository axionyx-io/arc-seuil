# frozen_string_literal: true

require "rails_helper"

# ADM-11 : enregistrer une tablette sur un site de l'entité, la renommer, voir son statut (hors ligne depuis) ; la
# réception est alertée d'un kiosque qui ne répond plus (mais pas d'une tablette éteinte depuis la veille).
RSpec.describe "Kiosques : enregistrement et statut (ADM-11)", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:globex_site) { create(:site, name: "Globex — siège", tenants: [ globex ]) }

  before { map_groups!(acme) }

  it "enregistre une tablette sur un site de l'entité, jamais sur celui d'une autre, et la renomme" do
    sign_in("b.keller")
    post "/app/kiosks", params: { kiosk: { name: "Tablette entrée", site: site.public_id, printer_name: "Étiquettes hall" } }, as: :json
    expect(response).to have_http_status(:created)
    kiosk = response.parsed_body["kiosk"]
    expect(kiosk).to include("name" => "Tablette entrée", "active" => false, "printer_name" => "Étiquettes hall")
    post "/app/kiosks", params: { kiosk: { name: "Pirate", site: globex_site.public_id } }, as: :json
    expect(response).to have_http_status(:not_found)
    patch "/app/kiosks/#{kiosk["public_id"]}", params: { kiosk: { name: "Tablette hall" } }, as: :json
    expect(response.parsed_body.dig("kiosk", "name")).to eq("Tablette hall")
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("kiosk.created", "kiosk.updated")
    delete "/app/session"
    sign_in("a.martin")
    post "/app/kiosks", params: { kiosk: { name: "X", site: site.public_id } }, as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it "donne « hors ligne depuis » et alerte la réception d'un kiosque muet depuis 5 min, pas d'une tablette éteinte la veille" do
    create(:kiosk, :activated, site: site, name: "Tablette muette", last_seen_at: 10.minutes.ago)
    create(:kiosk, :activated, site: site, name: "Tablette du soir", last_seen_at: 30.hours.ago)
    create(:kiosk, :activated, site: site, name: "Tablette active", last_seen_at: 1.minute.ago)
    sign_in("a.martin")
    get "/app/presence", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["kiosks_offline"].pluck("name")).to eq([ "Tablette muette" ])
    delete "/app/session"
    sign_in("b.keller")
    get "/app/kiosks", as: :json
    statuses = response.parsed_body["kiosks"].to_h { |k| [ k["name"], k["offline_since"] ] }
    expect(statuses["Tablette muette"]).to be_present
  end
end
