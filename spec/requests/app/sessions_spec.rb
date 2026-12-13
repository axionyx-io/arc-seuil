# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Connexion au back-office /app (SECU-03, SECU-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before do
    with_tenant(acme) { create(:group_role_mapping, group_dn: "cn=Seuil-Reception,ou=groups,dc=acme,dc=example", role: Role.built_in.find_by(key: "reception")) }
    with_tenant(globex) { create(:group_role_mapping, group_dn: "cn=Seuil-Reception,ou=groups-globex,dc=acme,dc=example", role: Role.built_in.find_by(key: "reception")) }
  end

  it "refuse l'accès sans session et sert le formulaire de connexion" do
    get "/app"
    expect(response).to redirect_to("/app/session/new")
    get "/app/session/new"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Identifiant")
  end

  it "connecte un collaborateur LDAP (factice), choisit son entité unique et sert la coquille Vue" do
    post "/app/session", params: { session: { login: "a.martin", password: "acme-demo-password" } }
    expect(response).to redirect_to("/app")
    expect(cookies["seuil_session"]).to be_present
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Acme SA").and include("visits.read_all")

    delete "/app/session"
    expect(response).to redirect_to("/app/session/new")
    get "/app"
    expect(response).to redirect_to("/app/session/new")
  end

  it "demande de choisir l'entité quand l'utilisateur en a plusieurs" do
    with_tenant(globex) do
      user = User.find_or_create_by!(login: "a.martin") { |u| u.name = "Anne Martin"; u.ad_guid = "7b1f0c1e-0001-4a1a-9a1a-000000000001" }
      create(:role_assignment, user: user, role: Role.built_in.find_by(key: "reception"))
    end
    post "/app/session", params: { session: { login: "a.martin", password: "acme-demo-password" } }
    get "/app"
    expect(response).to redirect_to("/app/tenant_selections")
    get "/app/tenant_selections"
    expect(response.body).to include("Acme SA").and include("Globex SA")
    post "/app/tenant_selections", params: { tenant_id: globex.public_id }
    expect(response).to redirect_to("/app")
    follow_redirect!
    expect(response.body).to include("Globex SA")
    expect(CrossTenant::AuditTrail.events_for(globex).map(&:action)).to include("session.tenant_selected")
    # Changer d'entité ferme les connexions temps réel autorisées pour la précédente (G5 PC1).
    expect_any_instance_of(Session).to receive(:disconnect_cable!) # rubocop:disable RSpec/AnyInstance
    post "/app/tenant_selections", params: { tenant_id: acme.public_id }
  end

  it "remet le compteur par compte à zéro après une connexion réussie (le verrou compte les échecs)", :frozen_clock do
    Rack::Attack.cache.store.clear
    4.times { post "/app/session", params: { session: { login: "a.martin", password: "faux" } } }
    post "/app/session", params: { session: { login: "a.martin", password: "acme-demo-password" } }
    expect(response).to redirect_to("/app")
    delete "/app/session"
    4.times do
      post "/app/session", params: { session: { login: "a.martin", password: "faux" } }
      expect(response).to have_http_status(:unprocessable_content)
    end
  ensure
    Rack::Attack.cache.store.clear
  end

  it "rejette un mauvais mot de passe puis verrouille après 5 tentatives (Rack::Attack)", :frozen_clock do
    Rack::Attack.cache.store.clear
    5.times do
      post "/app/session", params: { session: { login: "a.martin", password: "faux" } }
      expect(response).to have_http_status(:unprocessable_content)
    end
    post "/app/session", params: { session: { login: "a.martin", password: "acme-demo-password" } }
    expect(response).to have_http_status(:too_many_requests)
    expect(CrossTenant::AuditTrail.global_events.map(&:action)).to include("session.locked")
  ensure
    Rack::Attack.cache.store.clear
  end

  # Démo du 12/11/2026 : le formulaire bloqué affichait la réponse JSON brute. Page lisible (FR/DE/EN, vraie durée), CSP
  # propre qui autorise son style par empreinte ; un appel JSON garde sa réponse JSON.
  it "montre au formulaire bloqué une page lisible avec la durée réelle, et du JSON à un appel JSON", :frozen_clock do
    Rack::Attack.cache.store.clear
    html = { "Accept" => "text/html,application/xhtml+xml" }
    5.times { post "/app/session", params: { session: { login: "a.martin", password: "faux" } }, headers: html }
    post "/app/session", params: { session: { login: "a.martin", password: "faux" } }, headers: html
    expect(response).to have_http_status(:too_many_requests)
    expect(response.media_type).to eq("text/html")
    expect(response.headers["retry-after"]).to eq("900")
    expect(response.body).to include("Trop de tentatives de connexion", "Zu viele Anmeldeversuche", "Too many sign-in attempts",
                                     "<span data-minutes>15</span>", 'href="/app/session/new"')
    # Style par la feuille statique des pages d'erreur, aucun bloc en ligne ; CSP stricte des fichiers publics.
    expect(response.body).to include('<link rel="stylesheet" href="/seuil-error.css">')
    expect(response.body).not_to include("<style")
    expect(response.headers["content-security-policy"]).to include("style-src 'self'", "font-src 'self'")
    post "/app/session", params: { session: { login: "a.martin", password: "faux" } }, headers: { "Accept" => "application/json" }
    expect([ response.status, response.media_type, response.parsed_body["error"] ]).to eq([ 429, "application/json", "too_many_requests" ])
  ensure
    Rack::Attack.cache.store.clear
  end

  it "passe par le second facteur pour le compte de secours" do
    rescue_user = create(:user, :local, login: "secours", password: "mot-de-passe-de-secours-123")
    Authentication::Totp.enable!(rescue_user)
    with_tenant(acme) { create(:role_assignment, user: rescue_user, role: Role.built_in.find_by(key: "admin")) }

    post "/app/session", params: { session: { login: "secours", password: "mot-de-passe-de-secours-123" } }
    expect(response).to redirect_to("/app/session/otp")
    expect(cookies["seuil_session"]).to be_blank
    post "/app/session/verify_otp", params: { code: "000000" }
    expect(response).to have_http_status(:unprocessable_content)
    post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(rescue_user.reload.otp_secret).now }
    expect(response).to redirect_to("/app")
    expect(cookies["seuil_session"]).to be_present
  end

  it "sert les pages dans la langue demandée (FR/DE/EN) et garde le choix explicite (audit neutre du 26/11)" do
    get "/app/session/new", headers: { "HTTP_ACCEPT_LANGUAGE" => "en-GB,en;q=0.9" }
    expect(response.body).to include("Sign in") # sans choix : la langue du navigateur
    get "/app/session/new", params: { locale: "de" }
    expect(response.body).to include("Anmeldung")
    get "/app/session/new", headers: { "HTTP_ACCEPT_LANGUAGE" => "en-GB,en;q=0.9" }
    expect(response.body).to include("Anmeldung") # le choix l'emporte sur le navigateur
  end
end
