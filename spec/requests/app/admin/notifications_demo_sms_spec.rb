# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-03 (écran « Envois »), NOT-07, URG-07, NOT-04. Refonte visuelle 27/11, point 9 : en
# démonstration, un SMS remis par e-mail se voit dans « Envois » avec son TEXTE COMPLET (aperçu façon téléphone), le relais
# réel (adresse masquée) ou le motif du repli (plafond atteint…) ; hors démonstration, JAMAIS de contenu (ADR-0028 §1).
RSpec.describe "Envois : aperçu des SMS de démonstration (INT-03)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Acme — Lausanne", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:text) { "Acme SA : rappel de votre visite le 28.11. 10:30, Acme — Lausanne." }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      visit = create(:visit, site: hall)
      create(:notification, channel: "sms", template: "sms.visit_reminder", recipient: "+41791234567", status: "sent", simulated: true,
                            visit: visit, demo_body: text, demo_email: "equipe@acme.example", demo_relay: "relayed")
      create(:notification, channel: "sms", template: "sms.visit_reminder", recipient: "+41797654321", status: "sent", simulated: true,
                            visit: visit, demo_body: "Texte plafonné", demo_email: "equipe@acme.example", demo_relay: "capped")
      create(:notification, channel: "sms", template: "sms.wifi", recipient: "+41790001122", status: "sent", simulated: true, visit: visit)
    end
  end

  def rows
    get "/app/admin/notifications", as: :json
    response.parsed_body["notifications"]
  end

  it "en démonstration : texte complet, relais à l'adresse masquée, motif du plafond ; rien pour un SMS factice" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    sign_in("b.keller")
    relayed, capped, fake = rows.sort_by { |r| r["recipient"] }.values_at(2, 0, 1) # +41•••67, +41•••21, +41•••22
    expect(relayed["demo_sms"]).to include("body" => text, "relay" => "relayed", "relayed_to" => "e•••@acme.example", "time_zone" => "Europe/Zurich")
    expect(capped["demo_sms"]).to include("body" => "Texte plafonné", "relay" => "capped", "relayed_to" => nil)
    expect(fake).not_to have_key("demo_sms")
    expect(response.body).not_to include("equipe@acme.example", "+41791234567")
  end

  it "hors démonstration : jamais de contenu, même si une ligne en porte" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(false)
    sign_in("b.keller")
    expect(rows.map { |r| r.key?("demo_sms") }).to eq([ false, false, false ])
    expect(response.body).not_to include(text, "Texte plafonné")
  end
end
