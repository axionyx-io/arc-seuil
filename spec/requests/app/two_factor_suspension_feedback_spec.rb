# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : SECU-03, SECU-08, ADM-10 — point 5, geste G3 non validé par Axionyx (28/11 20h07) :
# (2) après la suspension (10 codes faux), l'écran disait « Code incorrect. », puis, au retour avec le BON mot de passe,
#     « Identifiant ou mot de passe incorrect. » : trompeur. Dès la suspension (le code qui la déclenche et tout code
#     suivant), et au retour SEULEMENT après un mot de passe correct, l'écran dit « Double authentification suspendue
#     jusqu'à HH:MM » (heure du site de l'entité) et que les administrateurs ont été prévenus par e-mail (le compte
#     suspendu, lui, ne reçoit pas l'alerte : ADR-0029). Mot de passe faux : réponse identique, suspendu ou non
#     (anti-énumération).
# (3) au Journal de l'entité : la ligne « Double authentification suspendue (15 min) » (évènement global du compte membre),
#     motif « account_locked » nommé, et l'e-mail aux administrateurs porte un acteur nommé (le compte suspendu).
RSpec.describe "Double authentification : suspension dite à l'écran et au Journal (SECU-03, ADM-10)", :roles do
  let(:acme) { create(:tenant, :acme, two_factor_required: true) }
  let(:password) { SignInHelpers::FAKE_PASSWORDS.fetch("acme") }

  before do
    create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ])
    map_groups!(acme)
    %w[a.martin b.keller].each do |login|
      post "/app/session", params: { session: { login: login, password: password } } # crée le compte (annuaire factice)
      Authentication::Totp.enroll!(User.find_by!(login: login), ROTP::Base32.random)
    end
    reset!
    Rack::Attack.cache.store.clear
  end

  def user(login = "a.martin") = User.find_by!(login: login)
  def login!(login = "a.martin", pass = password) = post("/app/session", params: { session: { login: login, password: pass } })
  def code!(code) = post("/app/session/verify_otp", params: { code: code })
  def alert_text = Nokogiri::HTML5(response.body).at_css("[role='alert']")&.text.to_s.squish

  def suspended_message
    until_at = (user.reload.locked_at + User::DIRECTORY_SUSPENSION).in_time_zone("Europe/Zurich").strftime("%H:%M")
    "Double authentification suspendue jusqu'à #{until_at} ; les administrateurs de votre entité ont été prévenus par e-mail."
  end

  it "dit la suspension dès le 10e code faux, à tout code suivant, et au retour après un mot de passe JUSTE" do
    login!
    9.times { code!("000000") }
    expect(alert_text).to eq("Code incorrect.")
    code!("000000") # 10e : suspension
    expect(alert_text).to eq(suspended_message)
    code!(ROTP::TOTP.new(user.otp_secret).now) # même un code juste, pendant la suspension
    expect(alert_text).to eq(suspended_message)
    expect(cookies["seuil_session"]).to be_blank
    reset!
    login! # retour, bon mot de passe
    expect(alert_text).to eq(suspended_message)
  end

  it "mot de passe faux : réponse identique pour un compte suspendu et un compte non suspendu (anti-énumération)" do
    user.update_columns(failed_logins: 10, locked_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    login!("a.martin", "faux")
    suspended = [ response.status, alert_text ]
    Rack::Attack.cache.store.clear
    login!("b.keller", "faux")
    expect(suspended).to eq([ response.status, alert_text ])
    expect(suspended).to eq([ 422, "Identifiant ou mot de passe incorrect." ])
  end

  it "le Journal de l'entité montre la suspension, et l'e-mail aux administrateurs a un acteur nommé" do
    login!
    10.times { code!("000000") }
    reset!
    sign_in_admin
    get "/app/audit_events", as: :json
    events = response.parsed_body["events"]
    expect(events.map { |e| e["action"] }).to include("two_factor.suspended")
    queued = events.find { |e| e["action"] == "notification.queued" && e.dig("after", "template") == "admin_mailer.two_factor_suspended" }
    expect(queued&.fetch("actor")).to eq("a.martin")
  end

  it "seuil:recette:unlock[login] lève la suspension et remet à zéro les codes faux du compte ; sans argument, de tous" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:recette:unlock")
    user.update_columns(failed_logins: 10, locked_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    user("b.keller").update_columns(failed_logins: 4) # rubocop:disable Rails/SkipsModelValidations
    Rake::Task["seuil:recette:unlock"].reenable
    expect { Rake::Task["seuil:recette:unlock"].invoke("a.martin") }.to output(/compteurs/).to_stdout
    expect([ user.reload.locked?, user.failed_logins, user("b.keller").failed_logins ]).to eq([ false, 0, 4 ])
    Rake::Task["seuil:recette:unlock"].reenable
    expect { Rake::Task["seuil:recette:unlock"].invoke }.to output(/compteurs/).to_stdout
    expect(user("b.keller").reload.failed_logins).to eq(0)
  end

  def sign_in_admin
    login!("b.keller")
    code!(ROTP::TOTP.new(user("b.keller").otp_secret).now)
    expect(cookies["seuil_session"]).to be_present
  end
end
