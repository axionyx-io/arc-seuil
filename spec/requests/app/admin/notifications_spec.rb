# frozen_string_literal: true

require "rails_helper"

# Écran « Envois » (INT-03) : statut, tentatives, motif ; jamais de contenu ; destinataire masqué ; administrateur.
RSpec.describe "Écran des envois (INT-03)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      create(:notification, template: "visitor_mailer.invitation", recipient: "marie@radium.example", status: "sent", attempts: 1)
      create(:notification, template: "visitor_mailer.wifi", recipient: "lise@atome.example", status: "failed", attempts: 1, error: "SMTP 550")
    end
    with_tenant(globex) { create(:notification, template: "host_mailer.visitor_arrived", recipient: "x@globex.example") }
  end

  it "liste les envois de l'entité, filtrables, destinataire masqué, sans Globex" do
    sign_in("b.keller")
    get "/app/admin/notifications", as: :json
    rows = response.parsed_body["notifications"]
    expect(rows.pluck("template")).to contain_exactly("visitor_mailer.invitation", "visitor_mailer.wifi")
    expect(rows.pluck("recipient")).to contain_exactly("m•••@radium.example", "l•••@atome.example")
    expect(response.body).not_to include("marie@", "globex")
    get "/app/admin/notifications", params: { status: "failed" }, as: :json
    expect(response.parsed_body["notifications"].first).to include("status" => "failed", "error" => "SMTP 550", "attempts" => 1)
  end

  it "est réservé à l'administrateur" do
    sign_in("a.martin")
    get "/app/admin/notifications", as: :json
    expect(response).to have_http_status(:forbidden)
  end
end
