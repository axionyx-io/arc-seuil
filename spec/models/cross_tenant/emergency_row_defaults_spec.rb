# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-01, URG-06, V2-9, décision d'Axionyx du 02/12 23h35 : les champs ajoutés par le
# lot B à CrossTenant::Emergency::Row (phone_masked, phone_source) sont nuls par défaut ; une ligne construite SANS eux (par
# le lot A, ligne « staff ») se rend dans la liste d'urgence (écran et PDF lu) et le rapport d'évacuation, sans erreur.
RSpec.describe "Ligne de la liste d'urgence sans les champs du lot B (décision 23h35)", :roles, type: :request do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:base_fields) do
    { tenant_name: "Acme SA", check_in_id: "staff-1", visitor_name: "Paul Staff", company: nil, host_name: nil, arrived_at: 1.hour.ago,
      left_at: nil, participants: 1, entrance: nil, mark_point: nil, marked_at: nil, marked_by: nil, kind: "staff", people: 1 }
  end

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ").gsub(/\s+/, " ")

  it "se construit sans phone_masked ni phone_source (nuls), et se rend à l'écran, au PDF et au rapport" do
    row = CrossTenant::Emergency::Row.new(**base_fields)
    expect([ row.phone_masked, row.phone_source ]).to eq([ nil, nil ])
    allow(CrossTenant::Emergency).to receive_messages(build_rows: [ row ], missing_rows: [ row ])
    map_groups!(acme)
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].sole).to include("visitor" => "Paul Staff", "phone_masked" => nil)
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect(response).to have_http_status(:ok)
    expect(pdf_text).to include("Paul Staff")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    patch "/app/evacuations/#{id}/end", as: :json
    get "/app/evacuations/#{id}/report.pdf"
    expect(response).to have_http_status(:ok)
    expect(pdf_text).to include("Paul Staff")
  end
end
