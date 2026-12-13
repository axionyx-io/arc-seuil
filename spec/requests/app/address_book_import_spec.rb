# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §11.1 « guide de migration depuis une solution SaaS (import des contacts) », Q-L3-17 ; VIS-10
# (carnet partagé ou personnel) ; VIS-07 (mêmes contrôles de fichier). Aperçu sans écriture, puis application ; doublons
# écartés (carnet existant et lignes répétées du fichier) ; droits par carnet ; journal en comptes seulement.
RSpec.describe "Back-office : import du carnet d'adresses (migration SaaS)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before { map_groups!(acme) }

  def csv(body) = Rack::Test::UploadedFile.new(StringIO.new(body), "text/csv", original_filename: "export.csv")

  EXPORT = <<~CSV # rubocop:disable RSpec/LeakyConstantDeclaration
    Prénom;Nom;Entreprise;E-mail;Téléphone
    Marie;Curie;Radium SA;marie.curie@radium.example;+41 21 555 55 55
    Lise;Meitner;Fission GmbH;;
    Niels;Bohr;Copenhague Conseil;niels.bohr@copenhague.example;
    Niels;Bohr;Copenhague Conseil;niels.bohr@copenhague.example;
    Ada;;Analytical Engines Ltd;;
    Alan;=HYPERLINK("http://x");Turing Ltd;;
  CSV

  it "prévisualise sans rien écrire, puis importe dans le carnet partagé en écartant les doublons" do
    with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie.curie@radium.example") }
    sign_in("a.martin")
    get "/app/visitors/import_template"
    expect(response.body).to start_with("Civilité;Prénom;Nom;Entreprise;Fonction;E-mail;Téléphone") # V2-4 ; point 2 de la fiche V2 : fonction

    post "/app/visitors/import", params: { file: csv(EXPORT), book: "shared" }
    preview = response.parsed_body
    expect(preview.slice("created", "duplicates", "rejected", "applied")).to eq("created" => 2, "duplicates" => 2, "rejected" => 2, "applied" => false)
    expect(preview["errors"].map { |e| e["line"] }).to eq([ 6, 7 ])
    expect(with_tenant(acme) { Visitor.count }).to eq(1)

    expect { post "/app/visitors/import", params: { file: csv(EXPORT), book: "shared", apply: "1" } }
      .to change { with_tenant(acme) { Visitor.shared.count } }.from(1).to(3)
    expect(response.parsed_body.slice("created", "duplicates", "rejected", "applied")).to eq("created" => 2, "duplicates" => 2, "rejected" => 2, "applied" => true)
    expect(with_tenant(acme) { Visitor.shared.map(&:full_name).sort }).to eq([ "Lise Meitner", "Marie Curie", "Niels Bohr" ])

    post "/app/visitors/import", params: { file: csv(EXPORT), book: "shared", apply: "1" }
    expect(response.parsed_body.slice("created", "duplicates")).to eq("created" => 0, "duplicates" => 4)
  end

  it "journalise l'application en comptes seulement, jamais une valeur importée ; l'aperçu n'est pas journalisé" do
    sign_in("a.martin")
    post "/app/visitors/import", params: { file: csv(EXPORT), book: "shared" }
    expect(with_tenant(acme) { AuditEvent.where(action: "visitor_book.imported").count }).to eq(0)
    post "/app/visitors/import", params: { file: csv(EXPORT), book: "shared", apply: "1" }
    event = with_tenant(acme) { AuditEvent.find_by!(action: "visitor_book.imported") }
    expect(JSON.parse(event.after)).to eq("created" => 3, "duplicates" => 1, "rejected" => 2, "book" => "shared")
    expect([ event.before, event.after ].join).not_to match(/Curie|Meitner|Bohr|radium|HYPERLINK/i)
  end

  it "importe dans le carnet personnel de l'hôte, qui ne peut pas écrire dans le carnet partagé" do
    sign_in("d.favre")
    post "/app/visitors/import", params: { file: csv(EXPORT), book: "shared", apply: "1" }
    expect(response).to have_http_status(:forbidden)
    post "/app/visitors/import", params: { file: csv(EXPORT), book: "own", apply: "1" }
    expect(response.parsed_body["created"]).to eq(3)
    host = User.find_by!(login: "d.favre")
    expect(with_tenant(acme) { [ Visitor.owned_by(host).count, Visitor.shared.count ] }).to eq([ 3, 0 ])
  end

  it "refuse l'import à qui n'a pas accès au carnet (sécurité)" do
    sign_in("c.rossi")
    post "/app/visitors/import", params: { file: csv(EXPORT), book: "own" }
    expect(response).to have_http_status(:forbidden)
    get "/app/visitors/import_template"
    expect(response).to have_http_status(:forbidden)
  end

  it "applique les contrôles de fichier de VIS-07 (trop de lignes : fichier refusé en entier, rien d'écrit)" do
    sign_in("a.martin")
    rows = Array.new(501) { |i| "P#{i};Nom#{i};;;" }
    post "/app/visitors/import", params: { file: csv("Prénom;Nom;Entreprise;E-mail;Téléphone\n#{rows.join("\n")}"), book: "shared", apply: "1" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("500")
    expect(with_tenant(acme) { Visitor.count }).to eq(0)
  end

  it "écrit dans l'entité de la session seulement, et ne compte pas les fiches d'une autre entité comme doublons" do
    with_tenant(globex) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie.curie@radium.example") }
    sign_in("a.martin")
    post "/app/visitors/import", params: { file: csv(EXPORT), book: "shared", apply: "1" }
    expect(response.parsed_body["created"]).to eq(3)
    expect(with_tenant(globex) { Visitor.count }).to eq(1)
    expect(with_tenant(acme) { Visitor.count }).to eq(3)
  end

  it "limite l'import à 30 par heure et par session", :frozen_clock do
    sign_in("a.martin")
    30.times { post "/app/visitors/import", params: { file: csv("Nom\nCurie"), book: "shared" } }
    expect(response).to have_http_status(:ok)
    post "/app/visitors/import", params: { file: csv("Nom\nCurie"), book: "shared" }
    expect(response).to have_http_status(:too_many_requests)
  end
end
