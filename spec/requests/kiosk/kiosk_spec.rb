# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Espace kiosque /kiosk (SECU-05, ADM-11, KIO-01)" do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall, name: "Tablette hall") }

  it "affiche l'écran d'activation sans jeton, et 401 en JSON" do
    get "/kiosk"
    expect(response).to have_http_status(:unauthorized)
    expect(response.body).to include("Activer cette tablette")
    get "/kiosk/state", headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)
    expect(response.parsed_body["error"]).to eq("kiosk_unauthenticated")
  end

  def activate!
    code = kiosk.issue_activation_code!
    post "/kiosk/activate", params: { code: code.downcase }
    expect(response).to redirect_to("/kiosk")
  end

  it "s'active par code (cookie HttpOnly limité à /kiosk) et sert la coquille sans lien vers /app" do
    post "/kiosk/activate", params: { code: "faux-code" }
    expect(response).to have_http_status(:unprocessable_content)
    activate!
    expect(cookies["seuil_kiosk_device"]).to be_present
    expect(response.headers["set-cookie"].to_s).to include("path=/kiosk").and include("httponly").and include("samesite=strict")
    get "/kiosk"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Hall commun").and include("data-context")
    expect(response.body).not_to include("/app/")
    # Au journal de chaque entité du site (contrôle d'Axionyx du 28/11 : la chaîne globale n'est pas lue par l'écran).
    expect([ acme, globex ].map { |t| CrossTenant::AuditTrail.events_for(t).map(&:action) }).to all(include("kiosk.activated"))
  end

  it "sert l'état du site (entités, fuseau, langues) et bat le cœur" do
    activate!
    get "/kiosk/state"
    state = response.parsed_body
    expect(state["tenants"].map { |t| t["name"] }).to contain_exactly("Acme SA", "Globex SA")
    expect(state["site"]["time_zone"]).to eq("Europe/Zurich")
    expect(state["kiosk"]["public_id"]).to eq(kiosk.public_id)
    post "/kiosk/heartbeat"
    expect(response.parsed_body["ok"]).to be(true)
    expect(kiosk.reload).to be_online
  end

  # ADM-01 ; : le nom de l'entité entre dans l'empreinte de configuration,
  # la borne relit son état au battement qui suit un renommage.
  it "change l'empreinte de configuration au battement après un renommage de l'entité" do
    activate!
    post "/kiosk/heartbeat"
    before = response.parsed_body["config_version"]
    expect(before).to be_present
    acme.update!(name: "Acme Renommée SA")
    post "/kiosk/heartbeat"
    expect(response.parsed_body["config_version"]).not_to eq(before)
    get "/kiosk/state"
    expect(response.parsed_body["tenants"].map { |t| t["name"] }).to include("Acme Renommée SA")
  end

  it "ne répond plus après révocation et renvoie vers l'accueil (KIO-15)" do
    activate!
    kiosk.revoke!
    get "/kiosk/state"
    expect(response).to have_http_status(:unauthorized)
    get "/kiosk"
    expect(response.body).to include(CGI.escapeHTML("Adressez-vous à l'accueil"))
  end

  it "n'accepte un code qu'une seule fois et limite les tentatives (Rack::Attack)", :frozen_clock do
    Rack::Attack.cache.store.clear
    code = kiosk.issue_activation_code!
    post "/kiosk/activate", params: { code: code }
    expect(response).to have_http_status(:found)
    post "/kiosk/activate", params: { code: code }
    expect(response).to have_http_status(:unprocessable_content)
    9.times { post "/kiosk/activate", params: { code: "XXXXXXXX" } }
    expect(response).to have_http_status(:too_many_requests)
  ensure
    Rack::Attack.cache.store.clear
  end

  it "refuse de poser une entité non rattachée au site de la tablette" do
    other = create(:tenant)
    expect { KioskApp::SiteScope.with_tenant_of_site(hall, other.public_id) { 1 } }.to raise_error(ActiveRecord::RecordNotFound)
    expect(KioskApp::SiteScope.with_tenant_of_site(hall, acme.public_id) { ActsAsTenant.current_tenant }).to eq(acme)
    expect(KioskApp::SiteScope.tenants_for(hall).first).to eq(acme) # entité principale d'abord
  end
end
