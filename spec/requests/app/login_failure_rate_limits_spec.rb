# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-08, SECU-03 — défaut trouvé par Axionyx, cadré par Axionyx (28/11 19h39) :
# config/initializers/rack_attack.rb comptait par adresse IP TOUTES les connexions et tous les codes de double
# authentification, réussis compris (30 POST /app/session, 10 codes / 15 min) ; quelqu'un qui change de compte (guide de
# test), ou une entreprise derrière une seule adresse (NAT), était bloqué 15 min au 11e code. Par adresse IP, seuls les
# ÉCHECS comptent (mot de passe faux, code faux), comptés par le contrôleur ; un succès ne consomme rien. Le verrou PAR
# COMPTE (10 codes faux = suspension) et la limite par compte (5 échecs) restent ; 30 échecs / 15 min / IP au plus.
RSpec.describe "Connexion : limites par adresse sur les échecs seulement (SECU-08)", :frozen_clock, :roles do
  let(:password) { "Secours-mot-de-passe-42" }

  before { Rack::Attack.cache.store.clear }
  after { Rack::Attack.cache.store.clear }

  def rescue_account(index)
    create(:user, :local, login: "secours-#{index}", name: "Compte de secours #{index}", password: password).tap do |user|
      Authentication::Totp.enroll!(user, ROTP::Base32.random)
    end
  end

  def sign_in_with_code(user)
    post "/app/session", params: { session: { login: user.login, password: password } }
    expect(response).to redirect_to("/app/session/otp")
    post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(user.reload.otp_secret).now }
    [ response.status, cookies["seuil_session"].present? ]
  end

  it "20 connexions RÉUSSIES (mot de passe + code) de comptes différents depuis une même adresse : aucun blocage" do
    accounts = Array.new(20) { |i| rescue_account(i) }
    outcomes = accounts.map do |user|
      outcome = sign_in_with_code(user)
      delete "/app/session"
      outcome
    end
    expect(outcomes).to all(eq([ 302, true ]))
  end

  it "31 mots de passe faux depuis une adresse (comptes différents) : le 31e essai reçoit 429" do
    30.times do |i|
      post "/app/session", params: { session: { login: "inconnu-#{i}", password: "faux" } }
      expect(response).to have_http_status(:unprocessable_content)
    end
    post "/app/session", params: { session: { login: "inconnu-30", password: "faux" } }
    expect(response).to have_http_status(:too_many_requests)
  end

  it "31 codes faux depuis une adresse (plusieurs comptes, aucun suspendu) : le 31e essai reçoit 429" do
    accounts = Array.new(4) { |i| rescue_account(i) }
    30.times do |i|
      user = accounts[i % 4]
      post "/app/session", params: { session: { login: user.login, password: password } } # mot de passe juste : ne compte pas
      post "/app/session/verify_otp", params: { code: "000000" }
      expect(response).to have_http_status(:unprocessable_content)
    end
    post "/app/session/verify_otp", params: { code: "000000" }
    expect(response).to have_http_status(:too_many_requests)
  end

  it "la force brute d'un code sur UN compte reste arrêtée par la suspension du compte (10 codes faux)" do
    user = rescue_account(0)
    post "/app/session", params: { session: { login: user.login, password: password } }
    10.times { post "/app/session/verify_otp", params: { code: "000000" } }
    expect(user.reload).to be_locked
    post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(user.otp_secret).now }
    expect(cookies["seuil_session"]).to be_blank
  end
end
