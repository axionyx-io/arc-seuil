# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-14 (l'écran suivant dépend d'une réponse) : le kiosque reçoit les règles, et le serveur les
# rejoue à l'arrivée ; un client qui saute un écran que les réponses n'autorisent pas à sauter est refusé.
RSpec.describe "Kiosque : règles conditionnelles du parcours (ADM-14)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) do
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "internal", version: 1, active: true, validity_days: 365)
      VisitorType.find_by!(key: "visitor").tap do |type| # identity host form policy summary
        create(:form_field, visitor_type: type, key: "accompagne", kind: "boolean")
        type.reload.update!(flow_rules: [ { "skip" => "policy", "field" => "accompagne", "equals" => true } ])
      end
    end
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def arrive(answers)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Léa", last_name: "Accompagnée" }.merge(answers) }
  end

  # Décision Axionyx 02/12 00h38 : les règles arrivent au kiosque dans le parcours PUBLIÉ (`journey`, aiguillage sur la
  # réponse) ; `flow` et `flow_rules`, servis aux tablettes d'avant la V2, sont tirés du parcours publié, jamais des colonnes.
  it "transmet les règles du type au kiosque, dans le parcours publié" do
    visitor_type
    get "/kiosk/state"
    type = response.parsed_body["tenants"].first["visitor_types"].find { |t| t["key"] == "visitor" }
    branch = type["journey"]["nodes"].find { |node| node["kind"] == "branch" }
    expect(branch.dig("condition", "field")).to eq("accompagne")
    expect(type["flow_rules"]).to eq([])
    expect(type["flow"]).to eq(with_tenant(acme) { Journey::Published.for(visitor_type, site_tenant: site.site_tenant_for(acme)).steps })
  end

  it "accepte l'arrivée sans signature quand la réponse saute le règlement, et le garde en mémoire du passage" do
    arrive(accompagne: "true")
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      expect(CheckIn.sole.skipped_screens).to eq([ "policy" ])
      expect(Signature.count).to eq(0)
      expect(AuditEvent.find_by!(action: "check_in.arrived").after_data).to include("skipped_screens" => [ "policy" ])
    end
  end

  it "exige la signature quand la réponse ne saute pas le règlement, même si le client l'a sauté" do
    arrive(accompagne: "false")
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to include("signature")
    arrive({})
    expect(response).to have_http_status(:unprocessable_content)
    expect(with_tenant(acme) { CheckIn.count }).to eq(0)
  end

  it "ne compte pas un règlement sauté par une règle parmi les signatures attendues (STA-02)" do
    arrive(accompagne: "true")
    row = with_tenant(acme) { Statistics.rows(Time.current.in_time_zone(site.zone).to_date, sites: [ site ]) }.sole
    expect(row).to include(arrivals: 1, policy_required: 0)
  end
end
