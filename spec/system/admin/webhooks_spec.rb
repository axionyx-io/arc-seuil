# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-08 : l'administrateur déclare un webhook, copie le secret montré une seule fois, puis voit les
# livraisons des événements de son entité.
RSpec.describe "Webhooks sortants (INT-08)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ])
  end

  it "déclare un webhook, montre le secret une fois, puis la livraison d'un événement" do
    sign_in_through_ui("b.keller")
    click_link "Webhooks"
    fill_in "URL (HTTPS)", with: "https://hooks.acme.example/seuil"
    uncheck "Départ"
    click_button "Ajouter"
    expect(page).to have_css("[data-testid='webhook-secret']", text: "montré une seule fois")
    endpoint = with_tenant(acme) { WebhookEndpoint.sole }
    expect(endpoint.events).not_to include("check_in.left")
    expect(page).to have_content(endpoint.secret)

    with_tenant(acme) { endpoint.deliveries.create!(event: "visit.created", payload: { "event" => "visit.created" }, status: "delivered", attempts: 1) }
    page.refresh # le secret ne revient jamais
    expect(page).to have_no_css("[data-testid='webhook-secret']")
    expect(page).to have_css("[data-testid='webhook-deliveries']", text: "Livrée")
  end
end
