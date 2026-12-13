# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-01, URG-03, URG-05, REC-05 (constat d'Axionyx cadré par Axionyx le 28/11 20h35, règle 5).
# La liste d'urgence compte une ligne par PERSONNE, même si des données ont deux passages pour la même fiche sur le site
# (doublon d'avant l'index, ou départ puis retour pendant une évacuation) : écran, PDF (copie hors ligne comprise),
# appel nominal et rapport. Un marquage fait sur le passage écarté reste celui de la personne.
RSpec.describe "Liste d'urgence : une ligne par personne", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ], assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } } ]) }

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ").gsub(/\s+/, " ")

  before { map_groups!(acme) }

  it "ne compte qu'une fois une personne partie puis revenue pendant l'évacuation (écran, PDF, appel, rapport)" do
    marie, first = with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie")
      [ visitor, create(:check_in, visit: create(:visit, site: hall, status: "arrived"), site: hall, visitor: visitor, arrived_at: 2.hours.ago) ]
    end
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall, status: "arrived"), site: hall, visitor: create(:visitor, last_name: "Bohr"), arrived_at: 1.hour.ago) }
    sign_in("c.rossi")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    post "/app/evacuations/#{id}/roll_call/marks", params: { check_in: first.public_id, point: "parking" }, as: :json
    with_tenant(acme) do # sortie puis retour pendant l'évacuation : deux passages listés pour la même fiche
      ArrivalRecorder.depart!(first.reload, origin: "desk")
      create(:check_in, visit: create(:visit, site: hall, status: "arrived"), site: hall, visitor: marie, arrived_at: Time.current)
    end

    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].count { |r| r["visitor"].to_s.include?("Curie") }).to eq(1)
    expect(response.parsed_body["counts"]).to include("total" => 2)
    get "/app/emergency.pdf", params: { site: hall.public_id, offline: 1 } # même PDF que la copie hors ligne
    expect(pdf_text.scan("Curie").size).to eq(1)
    expect(pdf_text).to include("2 personnes")
    get "/app/evacuations/#{id}/roll_call", as: :json
    expect(response.parsed_body["counts"]).to eq("total" => 2, "safe" => 1, "missing" => 1) # marquage gardé
    patch "/app/evacuations/#{id}/end", as: :json
    get "/app/evacuations/#{id}/report", as: :json
    expect(response.parsed_body["report"]).to include("people" => 2, "safe" => 1, "missing" => 1)
  end

  # Contrôle d'Axionyx du 28/11 21h11 : deux FICHES créées en double pour la même personne (deux onglets d'une borne
  # avant le verrou d'identité). La migration ne les fusionne pas (fiches et passages gardés) ; la liste d'urgence
  # dédoublonne aussi par identité dans l'entité (même nom normalisé ET même e-mail) ; deux homonymes sans e-mail
  # restent deux personnes.
  it "ne fusionne pas les fiches en double mais ne compte qu'une ligne pour la même identité ; jamais deux homonymes sans e-mail" do
    with_tenant(acme) do
      2.times do
        visitor = create(:visitor, first_name: "Tina", last_name: "Onglets", email: "tina.onglets@visiteurs.example")
        create(:check_in, visit: create(:visit, site: hall, status: "arrived"), site: hall, visitor: visitor, arrived_at: 1.hour.ago)
      end
      2.times do
        visitor = create(:visitor, first_name: "Jean", last_name: "Martin", email: nil)
        create(:check_in, visit: create(:visit, site: hall, status: "arrived"), site: hall, visitor: visitor, arrived_at: 1.hour.ago)
      end
    end
    require Rails.root.join("db/migrate/20261128220000_add_one_open_check_in_index").to_s
    migration = AddOneOpenCheckInIndex.new
    migration.verbose = false
    migration.send(:close_open_duplicates!) # traitement des doublons de la migration : par FICHE seulement
    expect(with_tenant(acme) { [ Visitor.where(last_name_normalized: "onglets").count, CheckIn.present.count ] }).to eq([ 2, 4 ])

    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    names = response.parsed_body["rows"].pluck("visitor")
    expect(names.count { |n| n.include?("Onglets") }).to eq(1)
    expect(names.count { |n| n.include?("Martin") }).to eq(2) # homonymes sans e-mail : deux personnes
    expect(response.parsed_body["counts"]).to include("total" => 3)
    get "/app/emergency.pdf", params: { site: hall.public_id, offline: 1 }
    expect(pdf_text.scan("Onglets").size).to eq(1)
    expect(pdf_text).to include("3 personnes")
  end
end
