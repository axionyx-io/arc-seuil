# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-01, URG-06, V2-9, décisions d'Axionyx du 02/12 23h35 et 23h44 (intégration A × B) :
# la ligne « staff » RÉELLE du lot A (kind « staff », arrived_at nul, aucun passage, aucun numéro) se rend dans la liste
# d'urgence (écran, PDF lu), le rapport d'évacuation (PDF lu) et son export JSON : l'heure manquante dit « déclaré·e sur le
# site » (libellé du lot A, pose A+B), aucun numéro n'est imprimé.
RSpec.describe "Ligne « staff » du lot A dans l'urgence et le rapport (23h44)", :roles, type: :request do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:staff) do
    CrossTenant::Emergency::Row.new(tenant_name: "Acme SA", check_in_id: nil, visitor_name: "Paul Staff", company: nil, host_name: nil,
                                    arrived_at: nil, left_at: nil, participants: 1, entrance: nil, mark_point: nil, marked_at: nil,
                                    marked_by: nil, kind: "staff", people: 1)
  end

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ").gsub(/\s+/, " ")

  it "se rend partout sans erreur, « déclaré·e sur le site » à la place de l'heure d'arrivée" do
    allow(CrossTenant::Emergency).to receive_messages(build_rows: [ staff ], missing_rows: [ staff ])
    map_groups!(acme)
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["rows"].sole).to include("visitor" => "Paul Staff", "arrived_at" => nil, "phone_masked" => nil)
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect(pdf_text).to include("Paul Staff", "déclaré·e sur le site")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    patch "/app/evacuations/#{id}/end", as: :json
    get "/app/evacuations/#{id}/report.pdf"
    expect(response).to have_http_status(:ok)
    expect(pdf_text).to include("Paul Staff", "déclaré·e sur le site")
    get "/app/evacuations/#{id}/report", as: :json
    expect(response).to have_http_status(:ok)
  end
end
