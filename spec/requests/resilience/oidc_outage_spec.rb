# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09, KIO-04, URG-01, DISP-02 (résilience R6 : fournisseur de connexion unique en panne)
# Microsoft Entra ID (ou tout fournisseur OIDC) injoignable : l'arrivée au kiosque et la liste d'urgence passent, une
# session déjà ouverte reste valable, la page de connexion renvoie au compte de secours ; jamais d'attente sans fin.
RSpec.describe "Résilience : fournisseur OIDC en panne", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:delivery) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" } } }
  let(:idp) { FakeOidc::Idp.new(name: "acme").stub! }

  before do
    resolve_idp_publicly!
    map_groups!(acme)
    configure_oidc!(acme, idp)
    with_tenant(acme) { create(:group_role_mapping, group_dn: "oidc:grp-securite", role: Role.built_in.find_by!(key: "security")) }
    CrossTenant::DirectorySync.run(directory: Seuil::Adapters::Directory::Fake.new, force: true, authorized_tenant_ids: :all)
  end

  def cut_idp!
    WebMock.reset!
    WebMock.stub_request(:any, /#{Regexp.escape(idp.host)}/).to_timeout
  end

  it "arrivée au kiosque et liste d'urgence lue par un agent connecté par Entra avant la panne" do
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    grant = idp.authorize(provider_url, "groups" => [ "grp-securite" ])
    get "/app/sso/callback", params: { code: grant[:code], state: grant[:state] }
    expect(response).to redirect_to("/app")
    cut_idp!

    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    host = response.parsed_body["hosts"].sole
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id, host: host["id"],
                                       answers: { first_name: "Marie", last_name: "Curie", company: "Radium SA" } }
    expect(response).to have_http_status(:created)

    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["rows"].pluck("visitor")).to include("Marie Curie")
    expect(WebMock).not_to have_requested(:any, /#{Regexp.escape(idp.host)}/)
  end

  it "nouvelle connexion pendant la panne : réponse bornée (≤ 2 × 5 s), puis immédiate une fois le circuit ouvert" do
    cut_idp!
    timings = Array.new(4) do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      post "/app/sso", params: { email: "bea.keller@acme.example" }
      if provider_url
        grant = idp.authorize(provider_url)
        get "/app/sso/callback", params: { code: grant[:code], state: grant[:state] }
      end
      expect(response.body).to include("Le fournisseur de connexion ne répond pas").and include('name="session[password]"')
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    end
    expect(timings).to all(be < 10)
    expect(WebMock).to have_requested(:post, idp.token_endpoint).times(3)
  end
end
