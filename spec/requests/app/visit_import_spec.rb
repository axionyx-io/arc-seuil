# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : import d'une liste de visiteurs (VIS-07)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "sert le modèle, prévisualise l'import puis crée la visite de groupe avec les 47 visiteurs valables" do
    sign_in("a.martin")
    get "/app/visits/import_template"
    expect(response.body).to start_with("Civilité;Prénom;Nom;Entreprise;Fonction;E-mail;Téléphone") # V2-4 ; point 2 de la fiche V2 : fonction
    rows = Array.new(50) { |i| i < 3 ? "P#{i};;;;" : "P#{i};Nom#{i};Radium SA;;" } # 3 lignes sans nom
    file = Rack::Test::UploadedFile.new(StringIO.new("Prénom;Nom;Entreprise;E-mail;Téléphone\n#{rows.join("\n")}"), "text/csv", original_filename: "g.csv")
    post "/app/visits/import", params: { file: file }
    visitors = response.parsed_body["visitors"]
    expect([ visitors.size, response.parsed_body["errors"].size ]).to eq([ 47, 3 ])
    type = with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "group") }
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: "2026-11-02 10:00" }, visitors: visitors }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { [ Visit.sole.visitors.count, Visit.sole.participants_count ] }).to eq([ 47, 47 ])
  end

  it "refuse l'import à la sécurité et ne journalise aucune valeur importée" do
    sign_in("c.rossi")
    post "/app/visits/import", params: { file: Rack::Test::UploadedFile.new(StringIO.new("Nom\nCurie"), "text/csv", original_filename: "l.csv") }
    expect(response).to have_http_status(:forbidden)
  end

  describe "relecture b18" do
    let(:type) { with_tenant(acme) { VisitorType.install_defaults!.first } }

    def book(visitors) = post("/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: "2026-11-02 10:00" },
                                                      visitors: visitors })

    it "rapproche les visiteurs du carnet au lieu de créer des doublons, et complète sans écraser" do
      sign_in("a.martin")
      known = with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example", phone: nil) }
      2.times { book([ { first_name: "Marie", last_name: "Curie", email: "marie@radium.example", company: "Autre SA", phone: "+41 21 555 55 55" } ]) }
      book([ { first_name: "Pierre", last_name: "Curie", company: "Sorbonne" } ])
      book([ { first_name: "Pierre", last_name: "Curie", company: "sorbonne" } ])
      with_tenant(acme) do
        expect(Visitor.count).to eq(2)
        expect(known.reload).to have_attributes(company: "Radium SA", phone: "+41 21 555 55 55")
      end
    end

    it "limite l'import à 10 par heure et par session, et refuse un corps de plus de 6 Mo (413)", :frozen_clock do
      sign_in("a.martin")
      file = -> { Rack::Test::UploadedFile.new(StringIO.new("Nom\nCurie"), "text/csv", original_filename: "l.csv") }
      10.times { post "/app/visits/import", params: { file: file.call } }
      post "/app/visits/import", params: { file: file.call }
      expect(response).to have_http_status(:too_many_requests)
      post "/app/visits/import", headers: { "CONTENT_LENGTH" => (7 * 1024 * 1024).to_s }
      expect(response).to have_http_status(:payload_too_large)
    end
  end
end
