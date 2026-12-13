# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-05, KIO-14, V2-2 ; revue du code de 57028c3e (Axionyx 22h54, point 1) et décision de 22h00,
# (1) : depuis le TÉLÉPHONE, sans rendez-vous, un nom et un e-mail tapés qui correspondent à un visiteur ayant signé ne
# valent AUCUNE dispense de signature (ni de consignes) : seule une origine « invitation » en vaut une au téléphone. À la
# tablette, la correspondance forte (nom ET e-mail) dispense toujours (comportement 1.0).
RSpec.describe "Kiosque : aucune dispense de signature depuis le téléphone (KIO-14)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "visitor" } } }
  let(:answers) { { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      marie = create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example")
      create(:signature, visitor: marie, policy: create(:policy, kind: "internal", version: 1, active: true))
    end
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def check_in(session, headers = {})
    session.post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                               host: TenantDirectory.host_token("d.favre", acme), answers: answers, locale: "fr" }, headers: headers
    session.response
  end

  it "à la tablette : la correspondance forte dispense (1.0) ; au téléphone : le règlement reste dû" do
    url = nil
    allow(QrImage).to receive(:data_uri).and_wrap_original { |original, value| (url = value) && original.call(value) }
    post "/kiosk/remote"
    path = URI(url).request_uri
    phone = open_session
    phone.get path
    remote = { KioskApp::BaseController::REMOTE_HEADER => Rack::Utils.parse_query(URI(path).query)["token"] }
    response = check_in(phone, remote)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to have_key("signature")
    expect(with_tenant(acme) { CheckIn.count }).to eq(0)

    expect(check_in(self)).to have_http_status(:created) # tablette : dispensée par sa signature valable
  end
end
