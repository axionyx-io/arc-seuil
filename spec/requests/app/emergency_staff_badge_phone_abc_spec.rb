# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-1 × V2-13 × V2-9 (assemblage des lots A, B et C ; majeur d'intégration C-I1 d'Axionyx),
# URG-01, URG-03, URG-05, URG-06. Sur un même site : un employé DÉCLARÉ (lot A, ligne « staff » sans passage, sans heure,
# sans badge ni téléphone) et un visiteur au badge n° 1234 (lot C) avec le numéro de sa visite saisi à la borne (lot B).
# Liste d'urgence (JSON et PDF lu), appel nominal, rapport d'évacuation : aucune erreur, chaque champ sur sa seule ligne.
RSpec.describe "Liste d'urgence : employé déclaré, badge numéroté et téléphone de la visite (A+B+C)", :midday, :roles do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }
  let(:site) do
    create(:site, name: "Acme — siège", tenants: [ acme ], assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } } ])
  end
  let!(:visitor_check_in) do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner")
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived", sms_phone: "+41791234567", sms_phone_source: "kiosk")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago, badge_number: "1234")
    end
  end

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:site_staff, site: site, name: "Émile Gardien", department: "Logistique") } # employé déclaré (lot A)
  end

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ")

  it "liste, imprime, appelle et rapporte l'employé déclaré et le visiteur sans erreur", :aggregate_failures do
    sign_in("c.rossi")
    get "/app/emergency", params: { site: site.public_id }, as: :json
    expect(response).to have_http_status(:ok)
    rows = response.parsed_body["rows"].index_by { |r| r["visitor"] }
    expect(rows.keys).to contain_exactly("Lise Meitner", "Émile Gardien")
    expect(rows["Lise Meitner"]).to include("badge_number" => "1234", "phone_source" => "kiosk")
    expect(rows["Lise Meitner"]["phone_masked"]).to be_present
    expect(rows["Émile Gardien"]).to include("badge_number" => nil, "phone_masked" => nil, "arrived_at" => nil, "employee" => true)

    get "/app/emergency.pdf", params: { site: site.public_id }
    expect(response).to have_http_status(:ok)
    expect(pdf_text).to include("Badge n°", "1234", "Émile Gardien", "Lise Meitner", "déclaré·e sur le site", "—")

    post "/app/evacuations", params: { site: site.public_id, drill: true }, as: :json
    evacuation = with_tenant(acme) { Evacuation.order(:id).last }
    get "/app/evacuations/#{evacuation.public_id}/roll_call", as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to contain_exactly("Lise Meitner", "Émile Gardien")
    post "/app/evacuations/#{evacuation.public_id}/roll_call/marks", params: { check_in: visitor_check_in.public_id, point: "parking" }, as: :json
    expect(response.parsed_body).to include("marked" => true)
    get "/app/emergency.pdf", params: { site: site.public_id }
    expect(pdf_text).to include("En sécurité (Parking)", "Non retrouvé")

    patch "/app/evacuations/#{evacuation.public_id}/end", as: :json
    expect(response).to have_http_status(:ok)
    get "/app/evacuations/#{evacuation.public_id}/report.pdf"
    expect(response).to have_http_status(:ok)
    expect(pdf_text).to include("Émile Gardien") # non pointé : nommé au rapport
  end
end
