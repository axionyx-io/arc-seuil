# frozen_string_literal: true

require "rails_helper"

# KIO-01 et décision ADM-03 : deux sites d'une même entité rendent deux kiosques différents,
# prouvé par /kiosk/state (textes du site + thème) ; l'état ne porte que la configuration, rien de personnel.
RSpec.describe "État du kiosque par site (KIO-01, ADM-03, ADM-06)" do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:siege) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:entrepot) { create(:site, name: "Acme — entrepôt", tenants: [ acme ]) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    with_tenant(acme) { VisitorType.install_defaults! }
    with_tenant(globex) { create(:visitor_type, key: "globex_only", name_i18n: { "fr" => "Réservé Globex" }) }
    siege.site_tenant_for(acme).update_settings!(colors: { "primary" => "#1f4e79" },
                                                 texts: { "welcome" => { "fr" => "Bienvenue au siège" }, "waiting_area" => { "fr" => "Salon du 1er" } })
    entrepot.site_tenant_for(acme).update_settings!(colors: { "primary" => "#7a1f3d" },
                                                    texts: { "welcome" => { "fr" => "Bienvenue à l'entrepôt" }, "instructions" => { "fr" => "Gilet obligatoire" } })
    # V2-18, décision Axionyx 02/12 23h46 : une couleur enregistrée n'atteint la tablette qu'à la publication.
    [ siege, entrepot ].each { |site| with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) } }
  end

  def state_of(site)
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    get "/kiosk/state"
    response.parsed_body
  end

  it "sert à chaque site d'Acme son thème et ses textes" do
    siege_tenant = state_of(siege)["tenants"].sole
    entrepot_tenant = state_of(entrepot)["tenants"].sole
    expect(siege_tenant.dig("theme", "colors", "primary")).to eq("#1f4e79")
    expect(entrepot_tenant.dig("theme", "colors", "primary")).to eq("#7a1f3d")
    expect(siege_tenant.dig("theme", "texts", "welcome", "fr")).to eq("Bienvenue au siège")
    expect(entrepot_tenant.dig("theme", "texts", "welcome", "fr")).to eq("Bienvenue à l'entrepôt")
    expect(siege_tenant["site_texts"]).to eq("waiting_area" => { "fr" => "Salon du 1er" })
    expect(entrepot_tenant["site_texts"]).to eq("instructions" => { "fr" => "Gilet obligatoire" })
  end

  it "sert sur le hall partagé les types et champs de chaque entité, sans fuite ni donnée personnelle" do
    tenants = state_of(hall)["tenants"].index_by { |t| t["name"] }
    acme_types = tenants.fetch("Acme SA")["visitor_types"]
    expect(acme_types.map { |t| t["key"] }).to eq(%w[visitor contractor group delivery candidate])
    expect(acme_types.first["fields"].map { |f| f["key"] }).to eq(%w[salutation first_name last_name company email]) # téléphone masqué ; civilité (V2-4)
    expect(tenants.fetch("Globex SA")["visitor_types"].map { |t| t["key"] }).to eq([ "globex_only" ])
    expect(tenants.fetch("Acme SA").to_json).not_to include("Réservé Globex")
    expect(response.body).not_to match(/@|\+41/)
  end
end
