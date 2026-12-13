# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-03 (2FA tous comptes, ajout Axionyx 27/11) — (L1 de la relecture de
# sécurité du 27/11 15h05), ordre d'Axionyx du 28/11, lot C : activer la double authentification obligatoire fermait les
# sessions des comptes non enrôlés, SAUF celle de l'administrateur qui l'active ; non enrôlé, il restait connecté sans
# second facteur (12 h au plus). Désormais sa session est fermée aussi, dans la même requête : la réponse le dit
# (enroll_required, adresse de l'enrôlement), la requête suivante du back-office mène à l'enrôlement imposé, et aucune
# route du back-office n'est atteignable avant un code juste. Un administrateur déjà enrôlé garde sa session.
RSpec.describe "Activation de la 2FA par un administrateur non enrôlé (SECU-03, L1)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  def admin = User.find_by!(login: "b.keller")
  def activate! = patch("/app/admin/tenant", params: { tenant: { two_factor_required: true } }, as: :json)

  it "ferme aussi la session de l'administrateur non enrôlé, dans la même requête, et le journalise" do
    sign_in("b.keller")
    activate!
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("enroll_required" => true, "location" => "/app/session/enroll")
    expect([ acme.reload.two_factor_required, Session.where(user: admin).count ]).to eq([ true, 0 ])
    expect(cookies["seuil_session"]).to be_blank
    event = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "two_factor.sessions_closed" }
    expect(event.after_data).to include("own_session" => true)
  end

  it "la requête suivante mène à l'enrôlement ; aucune route du back-office ni action avant le second facteur" do
    sign_in("b.keller")
    activate!
    get "/app"
    expect(response).to redirect_to("/app/session/enroll")
    get "/app/admin/tenant", as: :json
    expect(response).to redirect_to("/app/session/enroll")
    patch "/app/admin/tenant", params: { tenant: { two_factor_required: false } }, as: :json
    expect(acme.reload.two_factor_required).to be(true)
  end

  it "un code juste à l'enrôlement rouvre une session ; le back-office répond de nouveau" do
    sign_in("b.keller")
    activate!
    get "/app/session/enroll"
    expect(response).to have_http_status(:ok)
    secret = response.body[/data-secret="([A-Z2-7]+)"/, 1]
    post "/app/session/confirm_enrollment", params: { code: ROTP::TOTP.new(secret).now }
    expect([ admin.reload.otp_enabled?, Session.where(user: admin).count ]).to eq([ true, 1 ])
    get "/app/admin/tenant", as: :json
    expect(response).to have_http_status(:ok)
  end

  it "un administrateur déjà enrôlé garde sa session (rien ne change pour lui)" do
    sign_in("b.keller")
    Authentication::Totp.enroll!(admin, ROTP::Base32.random)
    activate!
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).not_to have_key("enroll_required")
    expect(Session.where(user: admin).count).to eq(1)
    get "/app/admin/tenant", as: :json
    expect(response).to have_http_status(:ok)
  end
end
