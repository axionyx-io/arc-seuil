# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-08 (webhooks signés). (ordre d'Axionyx du 28/11, lot C ; audit neutre du
# 26/11) : l'écran Webhooks renvoyait à l'API « pour le reste », alors que l'API n'a que 4 points d'accès en lecture
# (sites, annonces) ; la signature n'était vérifiable par personne sans récepteur. L'écran dit exactement ce que l'API
# permet, et « Vérifier la signature » construit le même envoi signé que les livraisons (ping), le passe au
# vérificateur intégré (la recette du guide : horodatage de moins de 5 minutes, HMAC-SHA256 sur la cible complète et
# le corps brut, comparaison en temps constant) et affiche « Signature vérifiée » avec ce qu'un récepteur reçoit.
RSpec.describe "Webhooks : vérification de la signature (INT-08)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ])
    with_tenant(acme) do
      WebhookEndpoint.create!(url: "https://hooks.acme.example/seuil?token=abc", events: %w[visit.created], secret: WebhookEndpoint.generate_secret)
    end
  end

  it "dit ce que l'API permet et montre « Signature vérifiée » sur un envoi d'essai, sans montrer le secret" do
    sign_in_through_ui("b.keller")
    click_link "Webhooks"
    intro = find("[data-testid='webhooks-intro']").text
    expect(intro).to include("GET /api/v1/sites", "GET /api/v1/announcements").and(include("ni une visite ni un passage"))
    expect(intro).not_to include("le reste")
    click_button "Vérifier la signature"
    within("[data-testid='webhook-signature-check']") do
      expect(page).to have_content("Signature vérifiée")
      expect(page).to have_content("/seuil?token=abc")
      expect(page).to have_content("X-Seuil-Signature : sha256=")
    end
    expect(page).to have_no_content(with_tenant(acme) { WebhookEndpoint.sole.secret })
    expect(with_tenant(acme) { WebhookDelivery.count }).to eq(0) # essai : aucune livraison, rien ne part sur le réseau
    expect_accessible("Webhooks, signature vérifiée")
  end
end
