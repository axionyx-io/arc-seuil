# frozen_string_literal: true

require "rails_helper"

# Appel nominal (URG-03) : toutes les entités du site (Q-L2-2), marquage idempotent et concurrent, points du site,
# évacuation terminée en lecture seule, rôles et isolation.
RSpec.describe "Appel nominal (URG-03)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) do
    create(:site, name: "Hall commun", tenants: [ acme, globex ],
                  assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } }, { "key" => "parc", "name_i18n" => { "fr" => "Parc" } } ])
  end
  let!(:acme_person) { with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, last_name: "Curie")) } }
  let!(:globex_person) { with_tenant(globex) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, last_name: "Planck")) } }
  let(:evacuation) { with_tenant(globex) { create(:evacuation, site: hall, drill: true) } }

  def mark(check_in, point = "parking")
    post "/app/evacuations/#{evacuation.public_id}/roll_call/marks", params: { check_in: check_in.public_id, point: point }, as: :json
  end

  before { map_groups!(acme) }

  it "laisse la sécurité d'Acme marquer à un point, y compris une personne de Globex, une seule fois, et annuler" do
    sign_in("c.rossi")
    get "/app/evacuations/#{evacuation.public_id}/roll_call", as: :json
    expect(response.parsed_body["rows"].pluck("visitor").join).to include("Curie", "Planck")
    expect(response.parsed_body["counts"]).to eq("total" => 2, "safe" => 0, "missing" => 2)
    mark(globex_person)
    expect(response.parsed_body).to include("marked" => true, "already" => false)
    mark(globex_person, "parc")
    expect(response.parsed_body).to include("already" => true, "point" => "parking") # premier marquage conservé
    get "/app/evacuations/#{evacuation.public_id}/roll_call", as: :json
    expect(response.parsed_body["counts"]).to include("safe" => 1, "missing" => 1)
    delete "/app/evacuations/#{evacuation.public_id}/roll_call/marks/#{globex_person.public_id}", as: :json
    expect(response.parsed_body).to eq("marked" => false)
    actions = CrossTenant::AuditTrail.events_for(acme).map(&:action)
    expect(actions).to include("roll_call.marked", "roll_call.unmarked")
  end

  it "trace qui a marqué et démarqué quelle personne (passage, point, heure, auteur), jamais son nom (G5 PC3)" do
    marker = sign_in("c.rossi")
    mark(globex_person)
    delete "/app/evacuations/#{evacuation.public_id}/roll_call/marks/#{globex_person.public_id}", as: :json
    events = CrossTenant::AuditTrail.events_for(acme)
    unmarked = events.reverse.find { |e| e.action == "roll_call.unmarked" }.after_data
    expect(unmarked).to include("check_in" => globex_person.public_id, "point" => "parking", "marked_by" => marker.public_id)
    expect(unmarked["marked_at"]).to be_present
    expect(unmarked.to_json + events.to_json).not_to include("Planck")
    expect(events.find { |e| e.action == "roll_call.marked" }.after_data).to include("check_in" => globex_person.public_id)
  end

  it "n'écrit ni n'efface aucune marque une fois l'évacuation terminée, même avec un objet chargé avant la fin (verrou)" do
    context = AuthContext.new(create(:user), acme)
    stale = Evacuation.unscoped.find(evacuation.id)
    CrossTenant::Emergency.mark!(evacuation, acme_person.public_id, point: "parking", context: context)
    evacuation.update!(ended_at: Time.current)
    expect(CrossTenant::Emergency.mark!(stale, globex_person.public_id, point: "parking", context: context)).to eq(:ended)
    expect(CrossTenant::Emergency.unmark!(stale, acme_person.public_id)).to eq(:ended)
    expect(ActsAsTenant.without_tenant { RollCallMark.where(evacuation: evacuation).count }).to eq(1)
  end

  it "ne crée qu'une marque pour deux marquages simultanés depuis deux points" do
    context = AuthContext.new(create(:user), acme)
    results = %w[parking parc].map { |point| Thread.new { CrossTenant::Emergency.mark!(evacuation, acme_person.public_id, point: point, context: context) } }.map(&:value)
    expect(results.map(&:last).count(true)).to eq(1)
    expect(ActsAsTenant.without_tenant { RollCallMark.where(evacuation: evacuation).count }).to eq(1)
  end

  it "refuse un point inconnu, une personne d'un autre site, une évacuation terminée, et l'hôte (404 neutre)" do
    sign_in("c.rossi")
    mark(acme_person, "toit")
    expect(response).to have_http_status(:unprocessable_content)
    elsewhere = with_tenant(acme) { create(:check_in, visit: create(:visit), site: create(:site, tenants: [ acme ])) }
    mark(elsewhere)
    expect(response).to have_http_status(:not_found)
    evacuation.update!(ended_at: Time.current)
    mark(acme_person)
    expect(response).to have_http_status(:not_found) # terminée, lancée par Globex : plus lisible par Acme (G5 PC3)
    own = with_tenant(acme) { create(:evacuation, site: hall, drill: true, started_at: 1.hour.ago, ended_at: 1.minute.ago) }
    post "/app/evacuations/#{own.public_id}/roll_call/marks", params: { check_in: acme_person.public_id, point: "parking" }, as: :json
    expect(response).to have_http_status(:conflict)
    delete "/app/session"
    sign_in("d.favre")
    get "/app/evacuations/#{evacuation.public_id}/roll_call", as: :json
    expect(response).to have_http_status(:not_found) # neutre : l'hôte ne voit pas l'évacuation
  end

  it "ramène une évacuation terminée au périmètre de l'entité : ni les présents des autres entités, ni les arrivées d'après (G5 PC3)" do
    sign_in("c.rossi")
    own = with_tenant(acme) { create(:evacuation, site: hall, drill: true, started_at: 2.hours.ago, ended_at: 1.hour.ago) }
    later = with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, arrived_at: 10.minutes.ago, visitor: create(:visitor, last_name: "Meitner")) }
    acme_person.update!(arrived_at: 3.hours.ago)
    get "/app/evacuations/#{own.public_id}/roll_call", as: :json
    names = response.parsed_body["rows"].pluck("visitor").join
    expect(names).to include("Curie")
    expect(names).not_to include("Planck", later.visitor.last_name)
    events = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "cross_tenant.read" }
    expect(events).to be_empty # aucune lecture inter-entités
    evacuation.update!(ended_at: Time.current)
    get "/app/evacuations/#{evacuation.public_id}/roll_call", as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "signale chaque marquage sur le canal de l'évacuation, sans donnée personnelle", type: :channel do
    context = AuthContext.new(create(:user), acme)
    expect { CrossTenant::Emergency.mark!(evacuation, acme_person.public_id, point: "parking", context: context) && EvacuationChannel.changed!(evacuation) }
      .to have_broadcasted_to(EvacuationChannel.stream_name(evacuation)).with(type: "changed")
  end
end
