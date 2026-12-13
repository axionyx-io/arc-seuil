# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-03, SECU-08 (2FA tous comptes, ajout Axionyx 27/11). Réglage d'entité « double authentification
# obligatoire » : un compte de l'annuaire passe, après son mot de passe, par l'enrôlement imposé (QR, code, codes de
# secours montrés une fois) ou par son code TOTP ; aucune session avant le second facteur ; codes de secours à usage
# unique ; même code TOTP refusé au second usage ; verrouillage après 10 échecs, levé par un administrateur. Réglage
# désactivé : comportement d'avant. La borne et l'API Bearer ne sont pas concernées.
RSpec.describe "Double authentification des comptes de l'annuaire (SECU-03, SECU-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:password) { SignInHelpers::FAKE_PASSWORDS.fetch("acme") }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  def require_two_factor!(tenant = acme) = tenant.update!(two_factor_required: true)
  def login!(login = "a.martin") = post("/app/session", params: { session: { login: login, password: password } })
  def user(login = "a.martin") = User.find_by!(login: login)

  def enroll!(login = "a.martin")
    login!(login)
    expect(response).to redirect_to("/app/session/enroll")
    get "/app/session/enroll"
    secret = response.body[/data-secret="([A-Z2-7]+)"/, 1]
    post "/app/session/confirm_enrollment", params: { code: ROTP::TOTP.new(secret).now }
    secret
  end

  def global_actions = AuditEvent.unscoped.where(tenant_id: nil).pluck(:action)

  it "réglage désactivé (défaut) : le compte de l'annuaire entre avec son seul mot de passe, comme avant" do
    expect(acme.two_factor_required).to be(false)
    login!
    expect(response).to redirect_to("/app")
    expect(cookies["seuil_session"]).to be_present
    expect(user.otp_enabled?).to be(false)
  end

  it "réglage actif, compte non enrôlé : enrôlement imposé avant toute session, rien d'écrit avant un code juste" do
    require_two_factor!
    login!
    expect(response).to redirect_to("/app/session/enroll")
    expect([ cookies["seuil_session"].presence, Session.count ]).to eq([ nil, 0 ])

    get "/app/session/enroll"
    expect([ response.status, response.headers["Cache-Control"] ]).to eq([ 200, "no-store" ])
    expect(response.body).to include("data:image/svg+xml;base64,").and match(/data-secret="[A-Z2-7]{32}"/)
    expect(user.reload.otp_secret).to be_nil

    post "/app/session/confirm_enrollment", params: { code: "000000" }
    expect([ response.status, Session.count, user.reload.otp_enabled? ]).to eq([ 422, 0, false ])
  end

  it "enrôlement confirmé : session ouverte, codes de secours montrés une fois, ni secret ni code au journal" do
    require_two_factor!
    secret = enroll!
    expect([ response.status, response.headers["Cache-Control"] ]).to eq([ 200, "no-store" ])
    codes = response.body.scan(/data-backup-code="([a-z0-9]+)"/).flatten
    expect([ codes.size, cookies["seuil_session"].present? ]).to eq([ Authentication::Totp::BACKUP_CODES, true ])
    expect([ user.reload.otp_enabled?, user.otp_secret ]).to eq([ true, secret ])
    expect(global_actions).to include("two_factor.enrolled", "session.login")
    expect(AuditEvent.unscoped.pluck(:before, :after).to_json).not_to include(secret, codes.first)
    # Relecture de sécurité du 27/11 (MEDIUM M1) : le premier qui a le mot de passe pourrait enrôler SON téléphone ; le
    # titulaire du compte est donc prévenu par e-mail à chaque enrôlement (contenu minimal, ni secret ni code).
    notice = Notification.unscoped.where(template: "admin_mailer.two_factor_enrolled")
    expect(notice.map(&:recipient)).to eq([ user.email ])
    get "/app"
    expect(response).to have_http_status(:ok)
  end

  it "réglage actif, compte enrôlé : mot de passe seul refusé, code TOTP exigé, le même code refusé au second usage" do
    require_two_factor!
    secret = enroll!
    delete "/app/session"

    login!
    expect(response).to redirect_to("/app/session/otp")
    expect(cookies["seuil_session"]).to be_blank
    post "/app/session/verify_otp", params: { code: "" }
    expect(response).to have_http_status(:unprocessable_content)

    travel 31.seconds do
      code = ROTP::TOTP.new(secret).now
      post "/app/session/verify_otp", params: { code: code }
      expect(response).to redirect_to("/app")
      delete "/app/session"
      login!
      post "/app/session/verify_otp", params: { code: code } # rejeu du même code
      expect(response).to have_http_status(:unprocessable_content)
      expect(cookies["seuil_session"]).to be_blank
    end
  end

  it "entre deux étapes : aucune route du back-office ni de l'API n'est atteignable" do
    require_two_factor!
    login!
    expect(response).to redirect_to("/app/session/enroll")
    get "/app"
    expect(response).to redirect_to("/app/session/enroll") # l'enrôlement en attente, jamais le back-office
    get "/app/visits", headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:found).or have_http_status(:unauthorized)
    get "/app/admin/tenant", headers: { "Accept" => "application/json" }
    expect(response).not_to have_http_status(:ok)
    get "/api/v1/ping"
    expect(response).to have_http_status(:unauthorized)
    expect(Session.count).to eq(0)
  end

  it "état intermédiaire court : expiré, il faut recommencer la connexion" do
    require_two_factor!
    login!
    travel 11.minutes do
      get "/app/session/enroll"
      expect(response).to redirect_to("/app/session/new")
      post "/app/session/confirm_enrollment", params: { code: "123456" }
      expect(response).to redirect_to("/app/session/new")
    end
  end

  it "accepte un code de secours une seule fois" do
    require_two_factor!
    enroll!
    codes = response.body.scan(/data-backup-code="([a-z0-9]+)"/).flatten
    delete "/app/session"

    login!
    post "/app/session/verify_otp", params: { code: codes.first.upcase }
    expect(response).to redirect_to("/app")
    delete "/app/session"

    login!
    post "/app/session/verify_otp", params: { code: codes.first }
    expect(response).to have_http_status(:unprocessable_content)
    expect(cookies["seuil_session"]).to be_blank
  end

  it "suspend après 10 codes faux (même réponse qu'un code faux), suspension levée plus tôt par un administrateur de l'entité" do
    require_two_factor!
    secret = enroll!
    delete "/app/session"
    login!
    Rack::Attack.cache.store.clear # limite par IP (Rack::Attack) distincte du verrou du compte
    User::LOCK_AFTER.times do
      post "/app/session/verify_otp", params: { code: "000000" }
      expect(response).to have_http_status(:unprocessable_content)
    end
    expect([ user.reload.locked?, global_actions.include?("two_factor.suspended") ]).to eq([ true, true ])

    # Suspendu : le bon code et le bon mot de passe sont refusés ; la suspension est dite (heure de fin) à qui a prouvé son
    # mot de passe (point 5, G3 d'Axionyx du 28/11 ; mot de passe faux : réponse générique,
    # spec/requests/app/two_factor_suspension_feedback_spec.rb).
    Rack::Attack.cache.store.clear
    post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(secret).now }
    expect([ response.status, cookies["seuil_session"].presence ]).to eq([ 422, nil ])
    login!
    expect(response.body).to include("Double authentification suspendue jusqu&#39;à")

    # Un administrateur d'Acme (enrôlé lui aussi) le débloque depuis « Rôles ».
    enroll!("b.keller")
    post "/app/admin/users/#{user.public_id}/unlock"
    expect([ response.status, user.reload.locked? ]).to eq([ 200, false ])
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("two_factor.unlocked")
  end

  # Décision Axionyx (Axionyx, 27/11 15h0x, délégation d'Axionyx) : un compte de l'annuaire n'est JAMAIS verrouillé
  # durablement par Seuil (la sécurité doit pouvoir se connecter pendant une évacuation) : 10 codes faux = suspension
  # TEMPORAIRE de 15 minutes (comme le mot de passe), e-mail d'alerte aux administrateurs de l'entité à chaque suspension.
  # Le verrou durable reste réservé au compte local de secours (SECU-08).
  it "10 codes faux : suspension temporaire de 15 minutes seulement, alerte aux administrateurs, puis le bon code passe" do
    require_two_factor!
    enroll!("b.keller") # un administrateur d'Acme, destinataire de l'alerte
    delete "/app/session"
    secret = enroll!
    delete "/app/session"
    login!
    Rack::Attack.cache.store.clear
    User::LOCK_AFTER.times { post "/app/session/verify_otp", params: { code: "000000" } }
    expect([ user.reload.locked?, global_actions.include?("two_factor.suspended") ]).to eq([ true, true ])
    recipients = Notification.unscoped.where(template: "admin_mailer.two_factor_suspended").map(&:recipient)
    expect(recipients).to include(user("b.keller").email)
    expect(recipients).not_to include(user.email) # le compte suspendu n'est pas prévenu à la place des administrateurs

    travel(User::DIRECTORY_SUSPENSION + 1.minute) do
      Rack::Attack.cache.store.clear
      expect(user.reload.locked?).to be(false) # jamais un verrou durable : levé seul, sans administrateur
      login!
      expect(response).to redirect_to("/app/session/otp")
      post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(secret).now }
      expect(response).to redirect_to("/app")
      expect(cookies["seuil_session"]).to be_present
    end
  end

  it "le compte local de secours, lui, reste verrouillé durablement après 15 minutes (SECU-08 inchangé)" do
    rescue_user = create(:user, :local)
    User::LOCK_AFTER.times { rescue_user.register_failed_login! }
    travel(User::DIRECTORY_SUSPENSION + 1.hour) { expect(rescue_user.reload.locked?).to be(true) }
  end

  def globex_role!(login = "a.martin", key = "reception")
    with_tenant(globex) do
      User.find_or_create_by!(login: login) { |u| u.name = "Anne Martin"; u.ad_guid = "7b1f0c1e-0001-4a1a-9a1a-000000000001" }
          .then { |u| create(:role_assignment, user: u, role: Role.built_in.find_by(key: key)) }
    end
  end

  # Consigne d'Axionyx du 27/11 15h3x (relecture de sécurité, L2 = isolation) : un administrateur d'une AUTRE entité,
  # qui n'exige pas la double authentification, ne lève jamais une suspension due à la règle d'une entité qui l'exige.
  it "un administrateur d'une entité qui n'exige pas la 2FA ne lève jamais la suspension (404 neutre)" do
    login! # a.martin existe (Acme)
    globex_role!
    require_two_factor!(globex)
    User::LOCK_AFTER.times { user.register_failed_login! }
    expect(user.reload.locked?).to be(true)

    login!("b.keller") # administrateur d'Acme ; Acme n'exige pas la 2FA
    post "/app/admin/users/#{user.public_id}/unlock"
    expect([ response.status, user.reload.locked? ]).to eq([ 404, true ])
  end

  # Consigne d'Axionyx du 27/11 15h3x (relecture de sécurité, M1) : un administrateur de SON entité remet à zéro la
  # double authentification d'un compte (téléphone perdu, ou enrôlé par un autre) ; le titulaire se ré-enrôle à sa
  # prochaine connexion ; ses sessions sont fermées ; jamais son propre compte ; jamais depuis une autre entité.
  it "remise à zéro du TOTP par un administrateur de son entité : sessions fermées, ré-enrôlement imposé" do
    require_two_factor!
    enroll!("b.keller")
    delete "/app/session"
    enroll!
    expect(Session.where(user: user).count).to eq(1)
    delete "/app/session"
    travel(31.seconds) # pas TOTP suivant (le code de l'enrôlement n'est jamais rejoué)
    login!("b.keller")
    post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(user("b.keller").otp_secret).now }
    expect(cookies["seuil_session"]).to be_present
    reset_login = user("b.keller")

    post "/app/admin/users/#{user.public_id}/reset_two_factor"
    expect(response).to have_http_status(:ok)
    expect([ user.reload.otp_enabled?, Session.where(user: user).count ]).to eq([ false, 0 ])
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("two_factor.reset")

    post "/app/admin/users/#{reset_login.public_id}/reset_two_factor" # jamais son propre compte
    expect(response).to have_http_status(:not_found)

    delete "/app/session"
    login!
    expect(response).to redirect_to("/app/session/enroll")
  end

  it "remise à zéro du TOTP refusée à l'administrateur d'une entité qui n'exige pas la 2FA (404 neutre)" do
    login!
    globex_role!
    require_two_factor!(globex)
    secret = ROTP::Base32.random
    Authentication::Totp.enroll!(user, secret)
    login!("b.keller") # Acme n'exige pas la 2FA
    post "/app/admin/users/#{user.public_id}/reset_two_factor"
    expect([ response.status, user.reload.otp_enabled? ]).to eq([ 404, true ])
  end

  # Consigne d'Axionyx du 27/11 15h3x (relecture de sécurité, L1) : activer la 2FA d'une entité ferme les sessions
  # ouvertes de ses comptes de l'annuaire NON enrôlés (une session ouverte avant l'activation n'a jamais vu de code) ;
  # celle de l'administrateur qui active, s'il n'est pas enrôlé, aussi
  # (spec/requests/app/two_factor_activation_self_spec.rb).
  it "activer la 2FA ferme les sessions ouvertes des comptes non enrôlés de l'entité" do
    login!
    expect(Session.where(user: user).count).to eq(1)
    login!("b.keller")
    patch "/app/admin/tenant", params: { tenant: { two_factor_required: true } }, as: :json
    expect(response).to have_http_status(:ok)
    expect([ Session.where(user: user).count, Session.where(user: user("b.keller")).count ]).to eq([ 0, 0 ])
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("two_factor.sessions_closed")
  end

  it "compte multi-entités : la règle s'applique si une seule de ses entités l'exige" do
    with_tenant(globex) do
      User.find_or_create_by!(login: "a.martin") { |u| u.name = "Anne Martin"; u.ad_guid = "7b1f0c1e-0001-4a1a-9a1a-000000000001" }
          .then { |u| create(:role_assignment, user: u, role: Role.built_in.find_by(key: "reception")) }
    end
    require_two_factor!(globex)
    login!
    expect(response).to redirect_to("/app/session/enroll")
    expect(cookies["seuil_session"]).to be_blank
  end

  it "réglage modifiable par settings.manage, journalisé, refusé à un autre rôle" do
    sign_in("b.keller") # administrateur
    get "/app/admin/tenant"
    expect(response.parsed_body.dig("tenant", "two_factor_required")).to be(false)
    patch "/app/admin/tenant", params: { tenant: { two_factor_required: true } }, as: :json
    expect(response.parsed_body.dig("tenant", "two_factor_required")).to be(true)
    expect(acme.reload.two_factor_required).to be(true)
    event = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "tenant.updated" }
    expect(event.after_data["fields"]).to include("two_factor_required")
    delete "/app/session"

    acme.update!(two_factor_required: false)
    sign_in("a.martin") # accueil
    patch "/app/admin/tenant", params: { tenant: { two_factor_required: true } }, as: :json
    expect(response).to have_http_status(:forbidden)
    expect(acme.reload.two_factor_required).to be(false)
  end

  it "la borne n'est pas concernée : activée et servie sans second facteur" do
    require_two_factor!
    site = create(:site, tenants: [ acme ])
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    get "/kiosk/state"
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["tenants"].sole["name"]).to eq("Acme SA")
  end

  it "l'API Bearer n'est pas concernée" do
    require_two_factor!
    _, token = with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Intranet", scopes: %w[read]) }
    get "/api/v1/ping", headers: { "Authorization" => "Bearer #{token}" }
    expect(response).to have_http_status(:ok)
  end
end
