# frozen_string_literal: true

require "rails_helper"

# Accès Wi-Fi à l'écran (NOT-03, Q-L2-4) au kiosque et au poste ; réglage du site par l'administrateur (Q2).
RSpec.describe "Wi-Fi invité : affichage et réglage (NOT-03, INT-04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:check_in) do
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: create(:visitor_type, send_wifi: true), scheduled_at: Time.current)
      create(:check_in, visit: visit, site: site, visitor: create(:visitor, email: nil))
    end
  end

  before do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase") # défaut Q2
    map_groups!(acme)
    st = site.site_tenant_for(acme)
    st.update!(settings: st.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Guest", wifi_passphrase: "Phrase-du-Jour-2026",
               wifi_passphrase_updated_at: Time.current)
  end

  describe "au kiosque" do
    before { post "/kiosk/activate", params: { code: kiosk.issue_activation_code! } }

    def wifi_status(token = QrToken.departure(check_in), tenant: acme)
      get "/kiosk/wifi", params: { tenant: tenant.public_id, token: token }
      response
    end

    it "répond « pending » puis l'accès complet avec son QR, sans cache" do
      expect(wifi_status.parsed_body).to eq("status" => "pending")
      with_tenant(acme) { GuestWifi.issue!(check_in) }
      body = wifi_status.parsed_body
      expect(body).to include("status" => "ready", "ssid" => "Acme-Guest", "password" => "Phrase-du-Jour-2026")
      expect(body["qr"]).to start_with("data:image/svg+xml")
      expect(response.headers["Cache-Control"]).to include("no-store")
    end

    it "refuse un jeton d'une autre entité, un passage clos et un accès déjà envoyé par e-mail (404)" do
      with_tenant(acme) { GuestWifi.issue!(check_in) }
      globex_check_in = with_tenant(globex) { create(:check_in) }
      expect(wifi_status(QrToken.departure(globex_check_in)).status).to eq(404)
      check_in.wifi_credential.update!(delivery: "email")
      expect(wifi_status.status).to eq(404)
      check_in.update!(left_at: Time.current)
      expect(wifi_status.status).to eq(404)
    end
  end

  it "montre l'accès à la réception, jamais à l'hôte ni pour un passage d'une autre entité" do
    with_tenant(acme) { GuestWifi.issue!(check_in) }
    sign_in("a.martin")
    get "/app/check_ins/#{check_in.public_id}/wifi", as: :json
    expect(response.parsed_body).to include("ssid" => "Acme-Guest")
    get "/app/presence", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["rows"].first["wifi"]).to eq("delivery" => "screen", "sent" => false, "displayable" => true)
    expect(response.body).not_to include("Phrase-du-Jour-2026") # la liste ne porte jamais le mot de passe
    globex_check_in = with_tenant(globex) { create(:check_in) }
    get "/app/check_ins/#{globex_check_in.public_id}/wifi", as: :json
    expect(response).to have_http_status(:not_found)
    delete "/app/session"
    sign_in("d.favre")
    get "/app/check_ins/#{check_in.public_id}/wifi", as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it "génère la phrase du jour en attente, l'active ensuite, jamais journalisée (G5 PC2)" do
    sign_in("b.keller")
    before = site.site_tenant_for(acme).wifi_passphrase
    post "/app/admin/sites/#{site.public_id}/wifi_passphrase", as: :json
    phrase = response.parsed_body["passphrase"]
    expect(phrase.length).to eq(19)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(site.site_tenant_for(acme).reload.wifi_passphrase).to eq(before) # en attente, pas encore remise
    post "/app/admin/sites/#{site.public_id}/activate_wifi_passphrase", as: :json
    expect(response.parsed_body["wifi"]).to include("passphrase_today" => true)
    expect(site.site_tenant_for(acme).reload.wifi_passphrase).to eq(phrase)
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:after).compact.join).not_to include(phrase)
    patch "/app/admin/sites/#{site.public_id}", params: { wifi: { ssid: "Acme-Guest", passphrase: phrase } }, as: :json
    expect(response).to have_http_status(:unprocessable_content) # même phrase que la précédente
    globex_site = create(:site, tenants: [ globex ])
    statuses = %w[wifi_passphrase activate_wifi_passphrase].map do |action|
      post "/app/admin/sites/#{globex_site.public_id}/#{action}", as: :json
      response.status
    end
    expect(statuses).to eq([ 404, 404 ])
  end

  it "annonce honnêtement l'échéance par e-mail : « prévue pour la journée », pas une heure que le réseau n'applique pas" do
    record = with_tenant(acme) do
      check_in.visitor.update!(email: "lise@atome.example")
      GuestWifi.issue!(check_in.reload)
    end
    mail = with_tenant(acme) { I18n.with_locale(:fr) { VisitorMailer.with(wifi_credential: record).wifi.message } }
    expect(mail.text_part.decoded).to include("Accès prévu pour la journée du")
    expect(mail.text_part.decoded).not_to include("Valable jusqu")
  end

  it "laisse l'administrateur régler SSID et phrase, sans jamais la renvoyer ni la journaliser" do
    sign_in("b.keller")
    patch "/app/admin/sites/#{site.public_id}", params: { wifi: { ssid: "Acme-Visiteurs", passphrase: "nouvelle-phrase-secrete" } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("site", "wifi")).to include("ssid" => "Acme-Visiteurs", "passphrase_set" => true, "passphrase_today" => true)
    expect(response.body).not_to include("nouvelle-phrase-secrete")
    expect(site.site_tenant_for(acme).reload.wifi_passphrase).to eq("nouvelle-phrase-secrete")
    raw = SiteTenant.connection.select_value("SELECT wifi_passphrase FROM site_tenants WHERE id = #{site.site_tenant_for(acme).id}")
    expect(raw).not_to include("secrete")
    audit = CrossTenant::AuditTrail.events_for(acme).map(&:after).compact.join
    expect(audit).to include("wifi_passphrase")
    expect(audit).not_to include("secrete")
  end
end
