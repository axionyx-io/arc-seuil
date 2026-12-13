# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : SECU-08 (compte de secours verrouillé : réponse identique, déblocage par un autre administrateur
# ou par la console, journal d'audit), SECU-06, ADM-09 (écran « Rôles »). Contre-épreuve sur 5ee848c0 : ni verrou, ni
# route de déblocage, ni tâche seuil:unlock.
RSpec.describe "Verrouillage du compte de secours (SECU-08)", :roles, type: :request do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:password) { "mot-de-passe-de-secours-123" }
  let!(:rescue_user) { create(:user, :local, login: "secours", password: password) }
  let!(:spare) { create(:user, :local, login: "secours.deux", password: password) }

  before do
    map_groups!(acme)
    map_groups!(globex)
    [ rescue_user, spare ].each { |user| Authentication::Totp.enable!(user) }
    with_tenant(acme) do
      admin = Role.built_in.find_by!(key: "admin")
      create(:role_assignment, user: rescue_user, role: admin, source: "manual")
      create(:role_assignment, user: spare, role: admin, source: "manual")
    end
  end

  def attempt(login, pass)
    Rack::Attack.cache.store.clear # le débit (SECU-08, Rack::Attack) est éprouvé ailleurs ; ici, le verrou du compte
    post "/app/session", params: { session: { login: login, password: pass } }
    # Message d'erreur dans la carte de connexion (refonte visuelle du 27/11) : même texte, même code, rien d'autre.
    [ response.status, Nokogiri::HTML(response.body).at_css("[data-testid='auth-message-alert'] span")&.text ]
  end

  def lock!(user) = user.update_columns(failed_logins: User::LOCK_AFTER, locked_at: Time.current) # rubocop:disable Rails/SkipsModelValidations

  it "répond au bon mot de passe d'un compte verrouillé exactement comme à un mot de passe faux (pas d'énumération)" do
    lock!(rescue_user)
    locked = attempt("secours", password)
    wrong = attempt("secours.deux", "faux-mot-de-passe")
    expect(locked).to eq(wrong)
    expect(locked.first).to eq(422)
    expect(locked.last).to eq(I18n.t("app.sessions.failures.invalid_credentials"))
  end

  it "répond au bon code TOTP d'un compte verrouillé pendant l'étape du code comme à un code faux" do
    expect(attempt("secours", password).first).to eq(302)
    lock!(rescue_user)
    post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(rescue_user.reload.otp_secret).now }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("app.sessions.failures.invalid_otp"))
    expect(cookies[App::BaseController::SESSION_COOKIE]).to be_blank
  end

  it "verrouille par le formulaire au 10e échec, affiche le verrou à l'administrateur, qui débloque ; journal : qui, quand" do
    10.times { attempt("secours", "faux-mot-de-passe") }
    expect(rescue_user.reload).to be_locked
    admin = sign_in("b.keller")
    get "/app/admin/roles", as: :json
    row = response.parsed_body["assignments"].find { |a| a.dig("user", "login") == "secours" }
    expect(row.dig("user", "locked")).to be(true)
    post "/app/admin/users/#{rescue_user.public_id}/unlock", as: :json
    expect(response).to have_http_status(:ok)
    expect(rescue_user.reload).to have_attributes(failed_logins: 0, locked_at: nil)
    event = with_tenant(acme) { AuditEvent.where(action: "rescue_account.unlocked").sole }
    expect([ event.actor, event.subject, event.after_data ]).to eq([ admin, rescue_user, { "by" => "admin" } ])
    expect(event.created_at).to be_within(1.minute).of(Time.current)
    expect(attempt("secours", password).first).to eq(302) # mot de passe accepté, étape TOTP
  end

  it "refuse le déblocage sans roles.manage (403), d'une autre entité, d'un compte de l'annuaire ou non verrouillé (404)" do
    lock!(rescue_user)
    sign_in("d.favre")
    post "/app/admin/users/#{rescue_user.public_id}/unlock", as: :json
    expect(response).to have_http_status(:forbidden)
    sign_in("f.dubois", slug: "globex") # administrateur de Globex : le compte n'a aucun rôle chez Globex
    post "/app/admin/users/#{rescue_user.public_id}/unlock", as: :json
    expect(response).to have_http_status(:not_found)
    acme_admin = sign_in("b.keller")
    post "/app/admin/users/#{acme_admin.public_id}/unlock", as: :json
    expect(response).to have_http_status(:not_found)
    post "/app/admin/users/#{spare.public_id}/unlock", as: :json
    expect(response).to have_http_status(:not_found)
    expect(rescue_user.reload).to be_locked
  end

  it "débloque par la console (seuil:unlock), recours du dernier administrateur, et le journalise (acteur console)" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:unlock")
    lock!(rescue_user)
    Rake::Task["seuil:unlock"].reenable
    expect { Rake::Task["seuil:unlock"].invoke("secours") }.to output(/débloqué/).to_stdout
    expect(rescue_user.reload).not_to be_locked
    event = CrossTenant::AuditTrail.global_events.find { |e| e.action == "rescue_account.unlocked" }
    expect([ event.actor_label, event.after_data ]).to eq([ "console", { "by" => "console" } ])
  end
end
