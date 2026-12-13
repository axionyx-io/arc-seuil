# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-03, URG-06, V2-1 ; contrôle du code du lot A par Axionyx (majeur 1, tranché par Axionyx) :
# le rapport d'une évacuation passée est FIGÉ. Désactiver ou retirer un employé déclaré ensuite ne réécrit ni le rapport,
# ni son PDF des non pointés, ni l'appel nominal terminé, et n'efface aucune marque d'appel : le nom et le service sont
# pris en photo au début de l'évacuation (et pour qui est déclaré pendant), le retrait est doux (deactivated_at).
RSpec.describe "Employés déclarés : rapport d'évacuation figé (URG-06, V2-1)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) do
    create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme ],
                  assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } } ])
  end

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ").gsub(/\s+/, " ")

  def snapshot(id)
    get "/app/evacuations/#{id}/report", as: :json
    report = response.parsed_body["report"]
    get "/app/evacuations/#{id}/report.pdf"
    text = pdf_text.sub(/Généré le .*?(?= \S+ \S+ —|\z)/, "")
    get "/app/evacuations/#{id}/roll_call", as: :json
    [ report, text.scan(/Paul Durand|Léa Roux|Logistique|Accueil/).sort, response.parsed_body.slice("counts", "rows") ]
  end

  before { map_groups!(acme) }

  it "garde rapport, PDF des non pointés, appel nominal et marques quand on désactive puis retire ensuite" do
    paul, lea = with_tenant(acme) do
      [ create(:site_staff, site: hall, name: "Paul Durand", department: "Logistique"),
        create(:site_staff, site: hall, name: "Léa Roux", department: "Accueil") ]
    end
    sign_in("b.keller")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    post "/app/evacuations/#{id}/roll_call/marks", params: { check_in: paul.public_id, point: "parking" }, as: :json
    patch "/app/evacuations/#{id}/end", as: :json
    before = snapshot(id)
    expect(before[0]).to include("people" => 2, "safe" => 1, "missing" => 1)
    expect(before[1]).to eq([ "Accueil", "Léa Roux" ]) # non pointée au PDF

    patch "/app/admin/site_staff/#{lea.public_id}", params: { site_staff: { active: false } }, as: :json
    delete "/app/admin/site_staff/#{paul.public_id}", as: :json
    expect(response).to have_http_status(:no_content)
    delete "/app/admin/site_staff/#{lea.public_id}", as: :json

    expect(snapshot(id)).to eq(before)
    expect(with_tenant(acme) { RollCallMark.where(site_staff_id: paul.id).count }).to eq(1)
    expect(with_tenant(acme) { SiteStaff.where(id: [ paul.id, lea.id ]).pluck(:deactivated_at) }).to all(be_present)
    get "/app/admin/site_staff", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["staff"]).to eq([]) # retirés de la liste et de la liste d'urgence vivante
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"]).to eq([])
  end

  it "fige aussi l'appel d'une évacuation EN COURS : un employé retiré pendant l'évacuation y reste, avec sa marque" do
    paul = with_tenant(acme) { create(:site_staff, site: hall, name: "Paul Durand", department: "Logistique") }
    sign_in("b.keller")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    delete "/app/admin/site_staff/#{paul.public_id}", as: :json
    get "/app/evacuations/#{id}/roll_call", as: :json
    expect(response.parsed_body["rows"].map { |r| r["visitor"] }).to eq([ "Paul Durand" ])
    late = with_tenant(acme) { create(:site_staff, site: hall, name: "Léa Roux", department: "Accueil") } # déclarée pendant
    get "/app/evacuations/#{id}/roll_call", as: :json
    expect(response.parsed_body["rows"].map { |r| r["visitor"] }).to eq([ "Léa Roux", "Paul Durand" ])
    patch "/app/evacuations/#{id}/end", as: :json
    delete "/app/admin/site_staff/#{late.public_id}", as: :json
    get "/app/evacuations/#{id}/report.pdf"
    expect(pdf_text).to include("Léa Roux").and include("Paul Durand")
  end
end
