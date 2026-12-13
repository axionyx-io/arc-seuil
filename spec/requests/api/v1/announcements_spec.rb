# frozen_string_literal: true

require "swagger_helper"

RSpec.describe "API v1 — annonces intranet (INT-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:issued) { with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Intranet", scopes: %w[read]) } }
  let(:Authorization) { "Bearer #{issued.last}" } # rubocop:disable RSpec/VariableName

  before do
    with_tenant(acme) do
      visit = create(:visit, site: hall, announce: true, announcement_title: "Délégation Radium", scheduled_at: 1.day.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: "Curie", company: "Radium SA"))
      create(:visit, site: hall, announce: false, scheduled_at: 1.day.from_now, purpose: "Confidentiel")
    end
    with_tenant(globex) { create(:visit, site: hall, announce: true, announcement_title: "Visite Globex", scheduled_at: 1.day.from_now) }
  end

  path "/api/v1/announcements" do
    get "Visites annoncées (30 prochains jours)" do
      tags "Intranet"
      produces "application/json", "application/rss+xml"
      security [ bearer: [] ]

      response "200", "annonces de l'entité du jeton : titre, date, site, entreprise visiteuse" do
        schema type: :object, properties: { items: { type: :array, items: { type: :object,
          properties: { id: { type: :string }, title: { type: :string }, starts_at: { type: :string, format: "date-time" },
                        site: { type: :string }, company: { type: :string, nullable: true }, tenant: { type: :string },
                        audience: { type: :string, nullable: true, description: "Équipes concernées (VIS-12)" },
                        visitors: { type: :array, items: { type: :string },
                                    description: "Noms des visiteurs, seulement si l'entité l'a activé (vide sinon)" } } } } }
        run_test! do |response|
          items = response.parsed_body["items"]
          expect(items.pluck("title")).to eq([ "Délégation Radium" ])
          expect(items.first).to include("company" => "Radium SA", "site" => "Hall commun")
          expect(response.body).not_to include("Globex", "Curie", "Confidentiel")
        end
      end

      response "401", "jeton absent ou invalide" do
        let(:Authorization) { "Bearer faux" } # rubocop:disable RSpec/VariableName
        run_test!
      end
    end
  end

  it "sert aussi un flux RSS 2.0" do
    get "/api/v1/announcements.rss", headers: { "Authorization" => "Bearer #{issued.last}" }
    expect(response.media_type).to eq("application/rss+xml")
    rss = Nokogiri::XML(response.body)
    expect(rss.xpath("//item/title").map(&:text)).to eq([ "Délégation Radium" ])
    expect(response.body).not_to include("Globex", "Curie")
  end
end
