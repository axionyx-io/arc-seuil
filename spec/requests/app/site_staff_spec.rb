# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-01, URG-03, URG-05, URG-06, V2-1 ; décisions Q1 et E1 d'Axionyx : la liste
# d'urgence garde une source INDÉPENDANTE du pointage, les employés DÉCLARÉS sur un site par le back-office (liste et
# import CSV/XLSX). Un employé déclaré figure sur la liste d'urgence (écran et PDF lu), dans l'appel nominal (marqué « en
# sécurité ») et dans le rapport d'évacuation, sans aucun pointage et avec le paramètre de pointage coupé. Le nom est
# chiffré en base ; chaque écriture est journalisée sans le nom ; jamais d'identifiant séquentiel ; Globex n'y lit rien.
RSpec.describe "Back-office : employés déclarés par site (V2-1)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) do
    create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ],
                  assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } } ])
  end

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ").gsub(/\s+/, " ")
  def upload(body, name = "employes.csv", type = "text/csv") = Rack::Test::UploadedFile.new(StringIO.new(body.b), type, original_filename: name)
  def audit(action) = with_tenant(acme) { AuditEvent.where(action: action).map(&:after_data) }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  it "déclare, modifie, désactive et retire un employé ; nom chiffré, journal sans nom", :aggregate_failures do
    expect(acme.reload.employee_presence_enabled).to be(false) # pointage coupé : la liste n'en dépend pas
    sign_in("b.keller")
    post "/app/admin/site_staff", params: { site_staff: { site: hall.public_id, name: "Anne Martin", department: "Logistique" } }, as: :json
    expect(response).to have_http_status(:created)
    id = response.parsed_body.dig("staff", "public_id")
    expect(id).to match(/\A\h{8}-/)
    get "/app/admin/site_staff", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["staff"]).to eq([ { "public_id" => id, "name" => "Anne Martin", "department" => "Logistique", "active" => true } ])
    raw = ActiveRecord::Base.connection.select_value("SELECT name FROM site_staff")
    expect(raw).not_to include("Anne")

    patch "/app/admin/site_staff/#{id}", params: { site_staff: { department: "Atelier", active: false } }, as: :json
    expect(response.parsed_body["staff"]).to include("department" => "Atelier", "active" => false)
    delete "/app/admin/site_staff/#{id}", as: :json
    expect(response).to have_http_status(:no_content)
    expect(with_tenant(acme) { [ SiteStaff.current.count, SiteStaff.count ] }).to eq([ 0, 1 ]) # retrait doux (URG-06)
    expect(audit("site_staff.created")).to eq([ { "site" => hall.public_id, "staff" => id } ])
    expect(audit("site_staff.updated")).to eq([ { "site" => hall.public_id, "staff" => id, "fields" => %w[department active] } ])
    expect(audit("site_staff.deleted")).to eq([ { "site" => hall.public_id, "staff" => id } ])
    expect(with_tenant(acme) { AuditEvent.where("action LIKE 'site_staff.%'").pluck(:after).join }).not_to include("Anne", "Martin")
  end

  it "importe un CSV puis un XLSX : aperçu sans écriture, application, doublons écartés, lignes refusées citées par numéro" do
    sign_in("b.keller")
    get "/app/admin/site_staff/import_template"
    expect(response.body).to start_with("Prénom;Nom;Service")
    csv = "Prénom;Nom;Service\nAnne;Martin;Logistique\nPaul;Durand;Atelier\nPaul;Durand;Atelier\n;;Accueil\nEve;=HYPERLINK(\"x\");\n"
    post "/app/admin/site_staff/import", params: { site: hall.public_id, file: upload(csv) }
    expect(response.parsed_body.slice("created", "duplicates", "rejected", "applied")).to eq("created" => 2, "duplicates" => 1, "rejected" => 2, "applied" => false)
    expect(response.parsed_body["errors"].map { |e| e["line"] }).to eq([ 5, 6 ])
    expect(with_tenant(acme) { SiteStaff.count }).to eq(0)
    post "/app/admin/site_staff/import", params: { site: hall.public_id, file: upload(csv), apply: "1" }
    expect(with_tenant(acme) { SiteStaff.all.map { |s| [ s.name, s.department ] }.sort }).to eq([ [ "Anne Martin", "Logistique" ], [ "Paul Durand", "Atelier" ] ])

    xlsx = build_xlsx([ %w[Prénom Nom Service], %w[Anne Martin Logistique], %w[Léa Roux Accueil] ])
    post "/app/admin/site_staff/import", params: { site: hall.public_id, file: upload(xlsx, "employes.xlsx", "application/octet-stream"), apply: "1" }
    expect(response.parsed_body.slice("created", "duplicates")).to eq("created" => 1, "duplicates" => 1)
    expect(audit("site_staff.imported")).to eq([ { "site" => hall.public_id, "created" => 2, "duplicates" => 1, "rejected" => 2 },
                                                 { "site" => hall.public_id, "created" => 1, "duplicates" => 1, "rejected" => 0 } ])
    expect(with_tenant(acme) { AuditEvent.where(action: "site_staff.imported").pluck(:after).join }).not_to include("Martin", "Roux")
  end

  it "liste d'urgence : l'employé déclaré figure à l'écran, au PDF lu, à l'appel nominal (marqué) et au rapport, sans pointage", :aggregate_failures do
    staff = with_tenant(acme) { create(:site_staff, site: hall, name: "Anne Martin", department: "Logistique") }
    with_tenant(acme) { create(:site_staff, site: hall, name: "Ancien Employé", active: false) }
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"]).to contain_exactly(include("check_in_id" => staff.public_id, "visitor" => "Anne Martin",
                                                                    "company" => "Logistique", "employee" => true, "host" => nil, "arrived_at" => nil))
    expect(response.parsed_body["counts"]).to include("total" => 1)
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect(pdf_text).to include("Anne Martin").and include("Logistique").and include("1 personne")
    expect(pdf_text).not_to include("Ancien")

    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    get "/app/evacuations/#{id}/roll_call", as: :json
    expect(response.parsed_body["counts"]).to eq("total" => 1, "safe" => 0, "missing" => 1)
    post "/app/evacuations/#{id}/roll_call/marks", params: { check_in: staff.public_id, point: "parking" }, as: :json
    expect(response.parsed_body).to include("marked" => true, "already" => false)
    expect(with_tenant(acme) { RollCallMark.sole.site_staff_id }).to eq(staff.id)
    get "/app/evacuations/#{id}/roll_call", as: :json
    expect(response.parsed_body["counts"]).to eq("total" => 1, "safe" => 1, "missing" => 0)
    expect(response.parsed_body["rows"].sole).to include("employee" => true, "mark" => include("point" => "parking"))
    patch "/app/evacuations/#{id}/end", as: :json
    get "/app/evacuations/#{id}/report", as: :json
    expect(response.parsed_body["report"]).to include("people" => 1, "safe" => 1, "missing" => 0)
    expect(with_tenant(acme) { EmployeePresence.count }).to eq(0)
  end

  it "compte à la fin un employé déclaré non pointé comme manquant (rapport et PDF des manquants)" do
    with_tenant(acme) { create(:site_staff, site: hall, name: "Paul Durand") }
    sign_in("c.rossi")
    post "/app/evacuations", params: { site: hall.public_id, drill: false }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    patch "/app/evacuations/#{id}/end", as: :json
    get "/app/evacuations/#{id}/report", as: :json
    expect(response.parsed_body["report"]).to include("people" => 1, "missing" => 1)
    get "/app/evacuations/#{id}/report.pdf"
    expect(pdf_text).to include("Paul Durand")
  end

  it "périmètre : Globex ne lit ni ne modifie les employés d'Acme ; elle ne les voit sur la liste que pendant une évacuation" do
    staff = with_tenant(acme) { create(:site_staff, site: hall, name: "Zoé Acme") }
    sign_in("f.dubois", slug: "globex") # administrateur de Globex
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.body).not_to include("Zoé Acme")
    patch "/app/admin/site_staff/#{staff.public_id}", params: { site_staff: { name: "Piraté" } }, as: :json
    expect(response).to have_http_status(:not_found)
    get "/app/admin/site_staff", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["staff"]).to eq([])
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].map { |r| r["visitor"] }).to eq([ "Zoé Acme" ])
  end
end
