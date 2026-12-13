# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-08, SECU-03, DISP-02 — question de G5 d'Axionyx (28/11 23h06), puis décision (A) de 23h22 :
# magasin des limites indisponible (deadlock persistant après rejeux, base du cache coupée) → échec FERMÉ pour la
# connexion (app/login/*) et les codes (app/otp/*) : essai refusé (429, même page lisible), ligne rate_limit.store_failed
# au journal Rails sans donnée personnelle, aucun compteur en mémoire. SEULE exemption : le compte LOCAL de secours (jamais
# un compte de l'annuaire), car son propre verrou durable est en base principale (users.failed_logins / users.locked_at,
# User#register_failed_login!, app/models/user.rb:75-85) : il entre avec les bons secrets, et 10 codes faux le
# verrouillent quand même. Les autres règles (kiosque, API, liens, exports, SSO) gardent leur repli.
RSpec.describe "Limites de connexion : échec FERMÉ quand le magasin est indisponible (SECU-08)", :frozen_clock, :roles do
  let(:password) { "Secours-mot-de-passe-42" }
  let(:store) { Seuil::RateLimitStore.build(SolidCache::Store.new(namespace: "spec-closed-#{SecureRandom.hex(4)}")) }
  let(:rescue_user) do
    create(:user, :local, login: "secours.ferme", name: "Compte de secours", password: password).tap do |u|
      Authentication::Totp.enroll!(u, ROTP::Base32.random)
    end
  end
  let(:acme) { create(:tenant, :acme) }

  around do |example|
    original = Rack::Attack.cache.store
    Rack::Attack.cache.store = store
    example.run
  ensure
    Rack::Attack.cache.store = original
  end

  before { map_groups!(acme) }

  def break_cache!(error)
    %i[lock_and_write read write delete_by_key].each { |method| allow(SolidCache::Entry).to receive(method).and_raise(error) }
  end

  def capture_logs
    logs = []
    allow(Rails.logger).to receive(:warn).and_wrap_original { |original, message| logs << message.to_s; original.call(message) }
    logs
  end

  def memory_counters = [ store.auth_fallback.size, store.fallback.instance_variable_get(:@data).keys.grep(%r{app/(login|otp)/}).size ]
  def code(user = rescue_user) = ROTP::TOTP.new(user.reload.otp_secret).now

  [ ActiveRecord::Deadlocked.new("Deadlock found when trying to get lock; try restarting transaction"),
    ActiveRecord::ConnectionNotEstablished.new("Can't connect to MySQL server on 'mysql' (111)") ].each do |error|
    context "with #{error.class.name.demodulize} persistant" do
      it "un compte ordinaire (annuaire) est refusé en 429 (mot de passe juste compris), rien en mémoire, journal sans clé" do
        break_cache!(error)
        logs = capture_logs
        post "/app/session", params: { session: { login: "b.keller", password: SignInHelpers::FAKE_PASSWORDS.fetch("acme") } },
                             headers: { "Accept" => "text/html" }
        expect(response).to have_http_status(:too_many_requests)
        expect(response.body).to include("Trop de tentatives de connexion")
        post "/app/session", params: { session: { login: "inconnu", password: "faux" } }
        expect(response).to have_http_status(:too_many_requests)
        expect([ memory_counters, cookies["seuil_session"].presence ]).to eq([ [ 0, 0 ], nil ])
        expect(logs.join).to include("rate_limit.store_failed")
        expect(logs.join).not_to include("b.keller", "inconnu", "127.0.0.1")
      end

      it "le compte LOCAL de secours entre avec ses bons secrets (mot de passe + code)" do
        rescue_user
        break_cache!(error)
        post "/app/session", params: { session: { login: rescue_user.login, password: password } }
        expect(response).to redirect_to("/app/session/otp")
        post "/app/session/verify_otp", params: { code: code }
        expect([ response.status, cookies["seuil_session"].present? ]).to eq([ 302, true ])
        expect(memory_counters).to eq([ 0, 0 ])
      end

      it "10 codes faux verrouillent quand même le compte de secours (verrou durable en base principale)" do
        rescue_user
        break_cache!(error)
        post "/app/session", params: { session: { login: rescue_user.login, password: password } }
        User::LOCK_AFTER.times { post "/app/session/verify_otp", params: { code: "000000" } }
        expect(rescue_user.reload).to have_attributes(failed_logins: User::LOCK_AFTER)
        expect(rescue_user).to be_locked
        post "/app/session/verify_otp", params: { code: code }
        expect(cookies["seuil_session"]).to be_blank
        travel 1.day
        post "/app/session", params: { session: { login: rescue_user.login, password: password } }
        post "/app/session/verify_otp", params: { code: code }
        expect(cookies["seuil_session"]).to be_blank # verrou durable : pas d'expiration
      end
    end
  end

  it "magasin sain : comportement inchangé (connexion avec code, compteurs dans Solid Cache, rien en mémoire)" do
    post "/app/session", params: { session: { login: rescue_user.login, password: password } }
    post "/app/session/verify_otp", params: { code: code }
    expect([ response.status, cookies["seuil_session"].present? ]).to eq([ 302, true ])
    expect(SolidCache::Entry.count).to be_positive
    expect(memory_counters).to eq([ 0, 0 ])
  end
end
