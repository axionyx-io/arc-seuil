# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-01, URG-03, URG-05, URG-06, KIO-10
# Audit neutre du 26/11 : un groupe de 6 enregistré à la borne faisait 1 ligne et comptait pour UNE
# personne : « 11 sur site » pour 16 personnes à l'écran Urgence, « 11 personnes » dans le PDF, « présents : 11 » au
# rapport. Et au hall partagé, la liste restait par entité malgré le registre partagé des deux côtés.
RSpec.describe "Liste d'urgence : un groupe compte pour ses participants", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ], assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } } ]) }

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ").gsub(/\s+/, " ")

  def present(tenant, name, participants: 1)
    with_tenant(tenant) do
      visit = create(:visit, site: hall, participants_count: participants, status: "arrived")
      create(:check_in, visit: visit, site: hall, arrived_at: 1.hour.ago, visitor: create(:visitor, last_name: name))
    end
  end

  def share!(tenant)
    site_tenant = hall.site_tenant_for(tenant)
    site_tenant.update!(settings: site_tenant.site_settings.merge(shared_registry: true).to_h)
  end

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  it "compte 16 personnes pour un groupe de 6 et 10 visiteurs seuls : écran, PDF, appel et rapport" do
    group = present(acme, "Responsable", participants: 6)
    10.times { |i| present(acme, "Seul#{i}") }
    sign_in("c.rossi")

    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["counts"]).to include("total" => 16, "missing" => 16)
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect(pdf_text).to include("16 personnes")

    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    post "/app/evacuations/#{id}/roll_call/marks", params: { check_in: group.public_id, point: "parking" }, as: :json
    get "/app/evacuations/#{id}/roll_call", as: :json
    expect(response.parsed_body["counts"]).to eq("total" => 16, "safe" => 6, "missing" => 10)
    patch "/app/evacuations/#{id}/end", as: :json
    get "/app/evacuations/#{id}/report", as: :json
    expect(response.parsed_body["report"]).to include("people" => 16, "safe" => 6, "missing" => 10, "points" => { "parking" => 6 })
  end

  it "montre tout le hall quand les deux entités partagent leur registre, avec la lecture journalisée" do
    2.times { |i| present(acme, "Acme#{i}") }
    3.times { |i| present(globex, "Globex#{i}") }
    share!(acme)
    share!(globex)
    sign_in("a.martin")

    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["counts"]["total"]).to eq(5)
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("cross_tenant.read")
  end

  # Revue sécurité du 27/11 (MEDIUM 1) : hors évacuation, le partage du registre ne montre que les VISITEURS des autres
  # entités, sans identifiant de passage, jamais leurs employés pointés.
  it "hors évacuation, ne montre ni les employés ni les identifiants de passage de l'autre entité" do
    present(globex, "GlobexVisiteur")
    with_tenant(globex) { create(:employee_presence, site: hall, user: create(:user, name: "Employé Globex"), arrived_at: 1.hour.ago) }
    share!(acme)
    share!(globex)
    sign_in("a.martin")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    rows = response.parsed_body["rows"]
    globex_rows = rows.select { |r| r["tenant"] == "Globex SA" }
    expect(globex_rows.pluck("visitor")).to eq([ "#{with_tenant(globex) { Visitor.last.full_name }}" ])
    expect(globex_rows.pluck("check_in_id")).to eq([ nil ])
    expect(response.body).not_to include("Employé Globex")
  end

  it "reste à l'entité courante tant qu'une seule entité partage son registre" do
    2.times { |i| present(acme, "Acme#{i}") }
    3.times { |i| present(globex, "Globex#{i}") }
    share!(acme)
    sign_in("a.martin")

    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["counts"]["total"]).to eq(2)
    expect(response.body).not_to include("Globex0")
  end
end
