# frozen_string_literal: true

require "swagger_helper"

RSpec.describe "API v1 — sites", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:globex_site) { create(:site, name: "Globex — siège", tenants: [ globex ]) }
  let(:issued) { with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Intranet", scopes: %w[read]) } }
  let(:Authorization) { "Bearer #{issued.last}" } # rubocop:disable RSpec/VariableName

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    hall
    globex_site
  end


  path "/api/v1/sites" do
    get "Sites de l'entité" do
      tags "Sites"
      produces "application/json"
      security [ bearer: [] ]

      response "200", "liste des sites rattachés à l'entité du jeton" do
        schema type: :object, properties: { sites: { type: :array, items: { type: :object,
          properties: { public_id: { type: :string }, name: { type: :string }, address: { type: :string, nullable: true },
                        time_zone: { type: :string }, shared: { type: :boolean } } } } }
        run_test! do |response|
          names = response.parsed_body["sites"].map { |s| s["name"] }
          expect(names).to contain_exactly("Acme — siège", "Hall commun")
          expect(response.body).not_to include("Globex — siège")
        end
      end
    end
  end

  path "/api/v1/sites/{id}" do
    get "Un site" do
      tags "Sites"
      produces "application/json"
      security [ bearer: [] ]
      parameter name: :id, in: :path, type: :string, description: "public_id du site"

      response "200", "site de l'entité" do
        let(:id) { hall.public_id }
        run_test! { |response| expect(response.parsed_body["shared"]).to be(true) }
      end

      response "404", "site d'une autre entité : introuvable (SECU-04)" do
        let(:id) { globex_site.public_id }
        run_test!
      end
    end
  end

  it "exige la portée read" do
    _, token = with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Écriture seule", scopes: %w[write]) }
    get "/api/v1/sites", headers: { "Authorization" => "Bearer #{token}" }
    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body["error"]).to eq("insufficient_scope")
  end
end
