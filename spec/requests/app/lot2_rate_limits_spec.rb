# frozen_string_literal: true

require "rails_helper"

# Limitation de débit des points du lot 2 (G5 PC1) : registre, présents, exports, poste d'accueil, par session.
RSpec.describe "Limites de débit du registre, des présents, des exports et du poste d'accueil", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  before do
    map_groups!(acme)
    sign_in("a.martin")
  end

  def hammer(times)
    statuses = []
    times.times do
      yield
      statuses << response.status
    end
    statuses
  end

  it "limite le registre à 60 lectures par minute" do
    statuses = hammer(61) { get "/app/registry", params: { site: site.public_id }, as: :json }
    expect(statuses.first(60).uniq).to eq([ 200 ])
    expect(statuses.last).to eq(429)
  end

  it "limite la vue des présents à 120 lectures par minute (interrogation de 5 s comprise)" do
    statuses = hammer(121) { get "/app/presence", params: { site: site.public_id }, as: :json }
    expect(statuses.first(120).uniq).to eq([ 200 ])
    expect(statuses.last).to eq(429)
  end

  it "limite les exports à 10 par 10 minutes, PDF et CSV confondus" do
    statuses = hammer(6) { get "/app/presence.csv", params: { site: site.public_id } }
    statuses += hammer(5) { get "/app/presence.pdf", params: { site: site.public_id } }
    expect(statuses.first(10).uniq).to eq([ 200 ])
    expect(statuses.last).to eq(429)
    exports = CrossTenant::AuditTrail.events_for(acme).count { |e| e.action == "export.created" }
    expect(exports).to eq(10)
  end

  it "compte aussi les exports demandés par ?format= ou par l'en-tête Accept (G5 de contrôle du PC1)" do
    statuses = hammer(4) { get "/app/presence", params: { site: site.public_id, format: "pdf" } }
    statuses += hammer(4) { get "/app/presence", params: { site: site.public_id }, headers: { "Accept" => "text/csv" } }
    statuses += hammer(3) { get "/app/presence", params: { site: site.public_id, format: "CSV" } }
    expect(statuses.first(10)).not_to include(429)
    expect(statuses.last).to eq(429)
    expect(response.media_type).to eq("application/json") # réponse du limiteur, pas un export
  end

  it "limite le poste d'accueil à 60 requêtes par minute" do
    statuses = hammer(61) { get "/app/check_ins/new", params: { site: site.public_id }, as: :json }
    expect(statuses.last).to eq(429)
    expect(statuses.first(60)).not_to include(429)
  end
end
