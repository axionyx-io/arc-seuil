# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-14, SECU-04, V2-14 : presence_check et la confirmation d'identité (lot A) rendent les faits du chemin
# (« déjà venu », document dû) ; ils restent sous la règle Rack::Attack « kiosk/arrival/device » (10 POST par minute et
# par appareil : empreinte du cookie de la borne, jeton du téléphone, sinon adresse), sans second mécanisme. Sans borne
# authentifiée, aucun fait ; au-delà de la limite, 429 sans fait ; une autre borne n'est pas touchée ; le téléphone est
# compté par son jeton.
RSpec.describe "Kiosque : limite de débit des réponses d'identification qui portent des faits (V2-14)", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:identity) { { first_name: "Léa", last_name: "Habituée", email: "lea@globex.example" } }
  let(:token) do
    with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type)
      QrToken.arrival(create(:visit_visitor, visit: visit, visitor: create(:visitor, **identity)), origin: "invitation")
    end
  end
  let(:routes) do
    {
      "/kiosk/presence_check" => -> { { tenant: acme.public_id, visitor_type: visitor_type.public_id, identity: identity } },
      # Lot A (décision de 22h00) : les faits du pré-annoncé viennent de la confirmation de l'identité, plus du lookup.
      "/kiosk/identification/confirm" => -> { { tenant: acme.public_id, ref: token } }
    }
  end

  before { map_groups!(acme) }

  def json = { "Accept" => "application/json" }

  def activate(session, device = create(:kiosk, site: site))
    session.post "/kiosk/activate", params: { code: device.issue_activation_code! }
    session
  end

  def facts?(body) = body.include?("returning") || body.include?("policy_due")

  it "sans borne authentifiée (aucun cookie, ou faux cookie) : 401, aucun fait" do
    routes.each do |path, params|
      post path, params: params.call, headers: json
      expect(response).to have_http_status(:unauthorized), path
      expect(facts?(response.body)).to be(false)
      cookies["seuil_kiosk_device"] = "faux-cookie-de-borne"
      post path, params: params.call, headers: json
      expect(response).to have_http_status(:unauthorized), path
      expect(facts?(response.body)).to be(false)
      cookies.delete("seuil_kiosk_device")
    end
  end

  it "borne valide : 10 réponses dans la minute, la 11e en 429 sans fait ; une autre borne n'est pas touchée" do
    routes.each do |path, params|
      Rack::Attack.cache.store.clear
      first = activate(open_session)
      10.times do
        first.post path, params: params.call, headers: json
        expect(first.response).to have_http_status(:ok), "#{path} #{first.response.status} #{first.response.body.first(120)}"
      end
      expect(facts?(first.response.body)).to be(true)
      first.post path, params: params.call, headers: json
      expect(first.response).to have_http_status(:too_many_requests), path
      expect(facts?(first.response.body)).to be(false)

      other = activate(open_session)
      other.post path, params: params.call, headers: json
      expect(other.response).to have_http_status(:ok), path
      expect(facts?(other.response.body)).to be(true)
    end
  end

  it "téléphone (X-Seuil-Remote) : même limite, comptée par son jeton" do
    tablet = activate(open_session, kiosk)
    url = nil
    allow(QrImage).to receive(:data_uri).and_wrap_original { |original, value| (url = value) && original.call(value) }
    tablet.post "/kiosk/remote"
    remote = { "X-Seuil-Remote" => Rack::Utils.parse_query(URI(url).query)["token"] }.merge(json)
    phone = open_session
    phone.get URI(url).request_uri
    10.times do
      phone.post "/kiosk/identification/confirm", params: routes["/kiosk/identification/confirm"].call, headers: remote
      expect(phone.response).to have_http_status(:ok)
    end
    phone.post "/kiosk/identification/confirm", params: routes["/kiosk/identification/confirm"].call, headers: remote
    expect(phone.response).to have_http_status(:too_many_requests)
    expect(facts?(phone.response.body)).to be(false)
    # La tablette elle-même (cookie de borne, autre clé) n'est pas comptée avec le téléphone.
    tablet.post "/kiosk/identification/confirm", params: routes["/kiosk/identification/confirm"].call, headers: json
    expect(tablet.response).to have_http_status(:ok)
  end
end
