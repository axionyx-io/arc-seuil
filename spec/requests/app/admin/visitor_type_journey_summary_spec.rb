# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, V2-14 : la liste et la fiche des types ne rendent plus
# flow / flow_rules ; elles résument le parcours PUBLIÉ du type (Journey::Published, même source que la tablette) :
# journey_summary = étapes dans l'ordre servi, branches = nombre d'aiguillages ; pour le site choisi (?site=) ou le site
# par défaut de l'entité. Un site d'une autre entité est introuvable (404).
RSpec.describe "Back-office : résumé du parcours publié d'un type (V2-14)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:geneve) { create(:site, name: "Acme — Genève", tenants: [ acme ]) }
  let!(:lausanne) { create(:site, name: "Acme — Lausanne", tenants: [ acme ]) }
  let(:contractor) do
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.find_by!(key: "contractor").tap { |type| create(:form_field, visitor_type: type, key: "hauteur", kind: "boolean") }
    end
  end
  let(:branched) do
    Journey::Legacy.document_for(%w[identity host form policy photo summary], [ { "skip" => "photo", "field" => "hauteur", "equals" => false } ])
  end

  before do
    map_groups!(acme)
    with_tenant(acme) { JourneyVersion.draft_for(contractor).save_draft!(branched) }
    KioskPublication.publish!(geneve.site_tenant_for(acme), author: nil)
    sign_in("b.keller")
  end

  def entry(params = {})
    get "/app/admin/visitor_types", params: params
    response.parsed_body["visitor_types"].find { |type| type["key"] == "contractor" }
  end

  it "résume le parcours publié au site choisi ; un site sans publication montre le parcours actuel du type" do
    expect(entry(site: geneve.public_id)).to include("journey_summary" => %w[identity host form policy photo summary], "branches" => 1)
    expect(response.parsed_body["journey_site"]).to eq(geneve.public_id)
    expect(entry(site: lausanne.public_id)).to include("journey_summary" => %w[identity host form policy tasks summary], "branches" => 0)
    expect(entry(site: geneve.public_id).keys).not_to include("flow", "flow_rules")
  end

  it "sans site choisi : le site par défaut de l'entité (sinon le premier) ; la fiche du type aussi" do
    expect(entry).to include("branches" => 1) # Genève, premier par le nom
    get "/app/admin/visitor_types/#{contractor.public_id}", params: { site: geneve.public_id }
    expect(response.parsed_body["visitor_type"]).to include("journey_summary" => %w[identity host form policy photo summary], "branches" => 1)
  end

  it "un site d'une autre entité est introuvable" do
    foreign = create(:site, name: "Globex — Bâle", tenants: [ globex ])
    get "/app/admin/visitor_types", params: { site: foreign.public_id }
    expect(response).to have_http_status(:not_found)
  end
end
