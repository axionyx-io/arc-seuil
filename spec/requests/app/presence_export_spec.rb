# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Export des présents (REC-03) : rôles, contenu, neutralisation des formules, journal sans nom, pas de cache.
RSpec.describe "Export des présents en PDF et CSV (REC-03)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      visit = create(:visit, site: site, status: "arrived", scheduled_at: Time.current)
      create(:check_in, visit: visit, site: site, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", company: "=HYPERLINK(\"x\")"))
      create(:check_in, visit: visit, site: site, visitor: create(:visitor, first_name: "Partie", last_name: "Déjà"),
                        arrived_at: 2.hours.ago, left_at: 1.hour.ago)
    end
  end

  def exports = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "export.created" }

  it "exporte en CSV (BOM, point-virgule, formules neutralisées) sans les partis, non mis en cache, journalisé sans nom" do
    sign_in("a.martin")
    get "/app/presence.csv", params: { site: site.public_id }
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.media_type).to eq("text/csv")
    body = response.body.force_encoding("UTF-8")
    expect(body).to start_with("﻿Entité;Visiteur;Entreprise;Hôte;Type;Arrivée")
    expect(body).to include("Marie Curie", "'=HYPERLINK")
    expect(body).not_to include("Partie Déjà")
    expect(exports.last.after_data).to eq("type" => "presence", "format" => "csv", "rows" => 1)
    expect(exports.last.after).not_to include("Curie")
  end

  it "exporte en PDF A4 paysage horodaté dans le fuseau du site" do
    sign_in("b.keller")
    get "/app/presence.pdf", params: { site: site.public_id }
    expect(response.media_type).to eq("application/pdf")
    reader = PDF::Reader.new(StringIO.new(response.body))
    text = reader.pages.map(&:text).join("\n")
    expect(text).to include("Présents sur site", "Acme — siège", "Marie Curie", "Europe/Zurich", "1 personne")
    expect(reader.pages.first.attributes[:MediaBox].map(&:round)).to eq([ 0, 0, 842, 595 ])
    expect(exports.last.after_data["format"]).to eq("pdf")
  end

  it "refuse l'export à l'hôte et à la sécurité (403), qui passe par la liste d'urgence" do
    %w[d.favre c.rossi].each do |login|
      sign_in(login)
      get "/app/presence.csv", params: { site: site.public_id }
      expect(response).to have_http_status(:forbidden)
      get "/app/presence.pdf", params: { site: site.public_id }
      expect(response).to have_http_status(:forbidden)
      delete "/app/session"
    end
    expect(exports).to be_empty
  end
end
