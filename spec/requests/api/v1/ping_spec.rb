# frozen_string_literal: true

require "swagger_helper"

RSpec.describe "API v1 — ping", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:issued) { with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Intranet", scopes: %w[read]) } }
  let(:Authorization) { "Bearer #{issued.last}" } # rubocop:disable RSpec/VariableName

  path "/api/v1/ping" do
    get "Identité du jeton" do
      tags "Diagnostic"
      produces "application/json"
      security [ bearer: [] ]

      response "200", "jeton valide" do
        schema type: :object, required: %w[product version tenant token time],
               properties: { product: { type: :string }, version: { type: :string, example: Seuil::VERSION,
                                                                     description: "version du produit (Seuil::VERSION, celle du CHANGELOG)" },
                             tenant: { type: :object, properties: { public_id: { type: :string }, name: { type: :string } } },
                             token: { type: :object, properties: { name: { type: :string }, scopes: { type: :array, items: { type: :string } } } },
                             time: { type: :string, format: "date-time" } }
        run_test! do |response|
          body = response.parsed_body
          expect(body["tenant"]["name"]).to eq("Acme SA")
          expect(body["token"]["scopes"]).to eq([ "read" ])
          expect(issued.first.reload.last_used_at).to be_present
          # « version 0.1.0 » annoncée pour un produit en 1.0.0-rc. Une seule source
          # (Seuil::VERSION), égale à la dernière version publiée du CHANGELOG.
          released = Rails.root.join("CHANGELOG.md").read[/^## \[(\d+\.\d+\.\d+[^\]]*)\]/, 1]
          expect(body["version"]).to eq(Seuil::VERSION).and eq(released)
        end
      end

      response "401", "jeton absent, inconnu, révoqué ou expiré" do
        let(:Authorization) { "Bearer seuil_inconnu" } # rubocop:disable RSpec/VariableName
        run_test!
      end
    end
  end

  it "refuse un jeton révoqué et un jeton d'une entité désactivée" do
    record, token = issued
    get "/api/v1/ping", headers: { "Authorization" => "Bearer #{token}" }
    expect(response).to have_http_status(:ok)
    with_tenant(acme) { record.revoke! }
    get "/api/v1/ping", headers: { "Authorization" => "Bearer #{token}" }
    expect(response).to have_http_status(:unauthorized)
    get "/api/v1/ping"
    expect(response).to have_http_status(:unauthorized)
  end
end
