# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Carnet d'adresses des visiteurs (VIS-10)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:other_host) { create(:user, login: "autre.hote", name: "Zoé Autre") }

  before { map_groups!(acme) }

  def book(owner, **attrs) = with_tenant(acme) { create(:visitor, owner_user: owner, **attrs) }

  def names(params = {})
    get "/app/visitors", params: params
    expect(response).to have_http_status(:ok)
    response.parsed_body["visitors"].map { |v| v["last_name"] }
  end

  it "montre à l'hôte son seul carnet personnel, jamais celui d'un autre hôte ni le carnet partagé" do
    favre = sign_in("d.favre")
    book(favre, last_name: "Curie", company: "Radium SA")
    book(other_host, last_name: "Bohr")
    book(nil, last_name: "Partagé")
    expect(names).to eq([ "Curie" ])
    get "/app/visitors/#{with_tenant(acme) { Visitor.find_by!(owner_user: other_host).public_id }}"
    expect(response).to have_http_status(:not_found)
  end

  it "montre tout à la réception, en lecture, avec le carnet d'origine de chaque fiche" do
    sign_in("a.martin")
    book(other_host, last_name: "Bohr")
    book(nil, last_name: "Partagé")
    get "/app/visitors"
    rows = response.parsed_body["visitors"].to_h { |v| [ v["last_name"], [ v["book"], v["owner"] ] ] }
    expect(rows).to eq("Bohr" => [ "private", "Zoé Autre" ], "Partagé" => [ "shared", nil ])
  end

  it "cherche par nom de famille, nom complet (dans les deux ordres) ou entreprise, sans accents ni majuscules" do
    sign_in("a.martin")
    book(nil, first_name: "Marie", last_name: "Curie", company: "Société Radium")
    book(nil, first_name: "Niels", last_name: "Bohr", company: "Copenhague")
    expect([ names(q: "CURIE"), names(q: "marie curie"), names(q: "Curie Marie"), names(q: "societe radium") ]).to all(eq([ "Curie" ]))
    expect(names(q: "Cur")).to eq([ "Curie" ]) # début de mot, jetons chiffrés
    expect(names(q: "Cu")).to eq([]) # 3 lettres au moins
  end

  it "cherche par hôte : visiteurs de ses visites et de son carnet personnel" do
    sign_in("a.martin")
    book(other_host, last_name: "Bohr")
    with_tenant(acme) do
      visit = create(:visit, site: site, host_user: other_host)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: "Curie"))
      create(:visitor, last_name: "Ailleurs")
    end
    expect(names(host: "Zoé").sort).to eq(%w[Bohr Curie])
    expect(names(host: "autre.hote").sort).to eq(%w[Bohr Curie])
    expect(names(host: "Zo")).to eq([]) # trois lettres au moins
  end

  it "réutilise une fiche du carnet pour une nouvelle visite sans créer de doublon" do
    favre = sign_in("d.favre")
    curie = book(favre, first_name: "Marie", last_name: "Curie", email: "marie@radium.example")
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: "2026-11-02 10:00" },
                                  visitors: [ { public_id: curie.public_id, last_name: "Curie" } ] }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { expect([ Visitor.count, Visit.last.visitors.sole ]).to eq([ 1, curie ]) }
  end

  it "refuse à l'hôte de réutiliser la fiche d'un autre hôte ou du carnet partagé" do
    sign_in("d.favre")
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    [ book(other_host, last_name: "Bohr"), book(nil, last_name: "Partagé") ].each do |visitor|
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: "2026-11-02 10:00" },
                                    visitors: [ { public_id: visitor.public_id, last_name: "x" } ] }
      expect(response).to have_http_status(:not_found)
    end
  end

  it "n'expose jamais le carnet d'une autre entité et ne journalise pas la recherche" do
    sign_in("a.martin")
    with_tenant(globex) { create(:visitor, last_name: "Curie") }
    logs = StringIO.new
    capture = ActiveSupport::Logger.new(logs)
    Rails.logger.broadcast_to(capture)
    expect(names(q: "Curie")).to eq([])
    expect(logs.string).not_to include("Curie")
  ensure
    Rails.logger.stop_broadcasting_to(capture)
  end

  it "ferme le carnet à la sécurité et limite la lecture en débit et en longueur de critère (PC3)", :frozen_clock do
    sign_in("c.rossi")
    get "/app/visitors"
    expect(response).to have_http_status(:forbidden)
    delete "/app/session"
    sign_in("a.martin")
    expect(names(q: "x" * 10_000, host: "y" * 10_000)).to eq([])
    Rack::Attack.cache.store.clear
    statuses = Array.new(61) { get("/app/visitors") }
    expect(statuses.last).to eq(429)
  ensure
    Rack::Attack.cache.store.clear
  end
end
