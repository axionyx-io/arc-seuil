# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09 (connexion unique OIDC par entité), SECU-03, SECU-04, ADM-09, SECU-08
# Contre un fournisseur OIDC simulé (FakeOidc::Idp) : flux du code avec PKCE, state et nonce ; jeton forgé, nonce rejoué,
# autre audience, groupe d'une autre entité ; compte de secours toujours présent (R1) ; session sans revalidation (R2).
RSpec.describe "Connexion unique OIDC /app/sso", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:idp) { FakeOidc::Idp.new(name: "acme").stub! }
  let!(:provider) { configure_oidc!(acme, idp) }
  let(:reception) { Role.built_in.find_by!(key: "reception") }
  let(:admin) { Role.built_in.find_by!(key: "admin") }

  before do
    resolve_idp_publicly!
    Seuil::Permissions.install_built_in_roles!
    with_tenant(acme) { create(:group_role_mapping, group_dn: "oidc:grp-reception", role: reception) }
    # Globex relie le MÊME identifiant de groupe à l'administrateur : ne doit rien donner par le fournisseur d'Acme.
    with_tenant(globex) { create(:group_role_mapping, group_dn: "oidc:grp-reception", role: admin) }
  end

  # Départ, autorisation simulée chez le fournisseur, retour : la réponse du retour.
  def sso_login(email = "bea.keller@acme.example", claims = {}, tamper: nil, **more)
    claims = claims.merge(more.transform_keys(&:to_s))
    post "/app/sso", params: { email: email }
    expect(provider_url).to be_present
    grant = idp.authorize(provider_url, { "groups" => [ "grp-reception" ] }.merge(claims))
    params = { code: grant[:code], state: grant[:state] }
    params = tamper.call(params) if tamper
    get "/app/sso/callback", params: params
    grant.merge(params)
  end

  def user = User.find_by(login: "bea.keller@acme.example")

  it "connecte par le fournisseur, crée le compte OIDC et ne donne que les rôles de l'entité du fournisseur" do
    post "/app/sso", params: { email: "Bea.Keller@ACME.example" }
    location = URI(provider_url)
    query = Rack::Utils.parse_query(location.query)
    expect("#{location.scheme}://#{location.host}#{location.path}").to eq(idp.authorization_endpoint)
    expect(query).to include("response_type" => "code", "client_id" => idp.client_id, "code_challenge_method" => "S256",
                             "redirect_uri" => "http://www.example.com/app/sso/callback", "scope" => "openid profile email",
                             "login_hint" => "bea.keller@acme.example")
    expect([ query["state"].length, query["nonce"].length, query["code_challenge"].length ]).to all(be >= 43)

    grant = idp.authorize(provider_url, "groups" => [ "GRP-Reception", "grp-inconnu" ])
    get "/app/sso/callback", params: { code: grant[:code], state: grant[:state] }
    expect(response).to redirect_to("/app")
    expect([ cookies["seuil_session"].present?, user.source, user.ad_guid, user.name ]).to eq([ true, "sso", nil, "Bea Keller" ])
    expect([ CrossTenant::Authentication.tenants_for(user).to_a, CrossTenant::Authentication.roles_for(user, acme).map(&:key) ])
      .to eq([ [ acme ], [ "reception" ] ])
    follow_redirect!
    expect(response.body).to include("Acme SA").and include("visits.read_all")
    login = AuditEvent.unscoped.where(action: "session.login").last
    # Rôle déduit du groupe du jeton : source sso_group, jamais ad_group (revue CDC du 14/11, LOW) ; c'est la source
    # visée par l'expiration de 30 jours (SsoMaintenance).
    expect([ login.after_data, with_tenant(acme) { RoleAssignment.where(user: user).pluck(:source, :ad_group_dn) } ])
      .to eq([ { "source" => "oidc" }, [ [ "sso_group", "oidc:grp-reception" ] ] ])
  end

  # 2FA tous comptes (SECU-03, ajout Axionyx 27/11) : la double authentification d'un compte de connexion unique est celle du
  # fournisseur d'identité ; le réglage de l'entité n'ajoute jamais le TOTP d'Arc Seuil par-dessus.
  it "réglage « double authentification obligatoire » actif : la connexion unique ouvre la session sans TOTP Seuil" do
    acme.update!(two_factor_required: true)
    sso_login
    expect(response).to redirect_to("/app")
    expect([ cookies["seuil_session"].present?, user.source, user.otp_enabled? ]).to eq([ true, "sso", false ])
  end

  it "page de départ : adresse du fournisseur tirée du serveur seulement (url= ignoré), no-store, script de notre origine" do
    post "/app/sso", params: { email: "bea.keller@acme.example", url: "https://evil.example/vol", redirect_uri: "https://evil.example/cb",
                               return_to: "//evil.example" }
    page = Nokogiri::HTML(response.body)
    link = page.at_css("a#sso-go")["href"]
    scripts = page.css("script").map { |script| [ script["src"], script.text.strip ] }
    expect([ response.status, link.start_with?("#{idp.authorization_endpoint}?"), response.body.include?("evil.example") ]).to eq([ 200, true, false ])
    expect(Rack::Utils.parse_query(URI(link).query)["redirect_uri"]).to eq("http://www.example.com/app/sso/callback")
    expect(response.headers.values_at("Cache-Control", "Referrer-Policy")).to eq([ "no-store", "no-referrer" ])
    expect(scripts).to all(satisfy { |src, inline| src.to_s.start_with?("/") && inline.empty? }) # aucun script en ligne ni d'ailleurs
    expect(scripts.map(&:first)).to include("/app-sso-continue.js")
    expect(response.headers["Content-Security-Policy"]).not_to include("unsafe-inline")
  end

  it "refuse un retour rejoué (state à usage unique) et un state d'une autre demande" do
    grant = sso_login
    expect(response).to redirect_to("/app")
    delete "/app/session"
    get "/app/sso/callback", params: { code: grant[:code], state: grant[:state] }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("expirée ou déjà utilisée").or include("Délai dépassé")

    sso_login(tamper: ->(p) { p.merge(state: "state-d-une-autre-demande") })
    expect(response).to have_http_status(:unprocessable_content)
    expect(user.sessions.count).to eq(0)
  end

  it "refuse un jeton forgé, d'une autre audience ou au nonce rejoué d'une demande précédente" do
    forged = ->(claims_override = {}, key: OpenSSL::PKey::RSA.generate(2048)) do
      lambda do |_request|
        nonce = idp.codes.values.last&.dig(:claims, "nonce")
        idp.codes.clear
        idp.json({ "id_token" => idp.id_token(idp.default_claims("nonce" => nonce, "groups" => [ "grp-reception" ]).merge(claims_override), key: key) })
      end
    end
    idp.stub!(token: forged.call)
    sso_login
    expect(response).to have_http_status(:unprocessable_content)

    idp.stub!(token: forged.call({ "aud" => "seuil-globex" }, key: idp.key))
    sso_login
    expect(response).to have_http_status(:unprocessable_content)

    # Nonce d'une demande précédente : jeton valable par ailleurs, mais pour une autre demande.
    idp.stub!(token: forged.call({ "nonce" => "nonce-d-une-demande-precedente" }, key: idp.key))
    sso_login
    expect(response).to have_http_status(:unprocessable_content)
    expect(User.where(source: "sso")).to be_empty
    reasons = AuditEvent.unscoped.where(action: "session.login_failed").order(:id).map { |e| e.after_data["reason"] }
    expect(reasons).to eq(%w[sso_token_bad_signature sso_token_audience sso_token_nonce])
  end

  it "PKCE : un vérificateur qui ne correspond pas au défi est refusé par le fournisseur (sso_rejected)" do
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    grant = idp.authorize(provider_url, "groups" => [ "grp-reception" ])
    idp.codes[grant[:code]][:challenge] = "defi-qui-ne-correspond-pas"
    get "/app/sso/callback", params: { code: grant[:code], state: grant[:state] }
    expect(response).to have_http_status(:unprocessable_content)
    expect(AuditEvent.unscoped.where(action: "session.login_failed").last.after_data["reason"]).to eq("sso_rejected")
  end

  it "groupe relié seulement dans une autre entité : aucun rôle, connexion refusée" do
    with_tenant(acme) { GroupRoleMapping.where(group_dn: "oidc:grp-reception").destroy_all }
    sso_login
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("aucun rôle")
    with_tenant(globex) { expect(RoleAssignment.where(user: user)).to be_empty }
  end

  it "suit les groupes à chaque connexion : un groupe retiré retire son rôle ; une attribution manuelle reste" do
    sso_login("bea.keller@acme.example", "sub" => "bea-stable")
    with_tenant(acme) { create(:role_assignment, user: user, role: Role.built_in.find_by!(key: "host"), source: "manual") }
    delete "/app/session"
    sso_login("bea.keller@acme.example", "sub" => "bea-stable", "groups" => [])
    expect(response).to redirect_to("/app")
    expect(CrossTenant::Authentication.roles_for(user, acme).map(&:key)).to eq([ "host" ])
    expect(AuditEvent.unscoped.where(action: "role.revoked").last.before_data).to include("group" => "oidc:grp-reception")
  end

  it "ne rattache jamais un compte existant par son login (annuaire, secours) : sso_account_conflict" do
    existing = create(:user, login: "bea.keller@acme.example", source: "ldap")
    sso_login
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("existe déjà")
    expect([ existing.reload.source, with_tenant(acme) { SsoIdentity.count } ]).to eq([ "ldap", 0 ])
  end

  it "login hors des domaines prouvés du fournisseur : refus (une entité ne crée pas de compte au domaine d'une autre)" do
    sso_login("bea.keller@acme.example", "preferred_username" => "ceo@globex.example")
    expect(response).to have_http_status(:unprocessable_content)
    expect(User.find_by(login: "ceo@globex.example")).to be_nil
  end

  it "domaine non prouvé, fournisseur désactivé ou adresse inconnue : aucune redirection" do
    with_tenant(acme) { provider.domains.update_all(verified_at: nil) } # rubocop:disable Rails/SkipsModelValidations
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Aucune connexion unique")
    with_tenant(acme) { provider.domains.update_all(verified_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
    with_tenant(acme) { provider.update!(enabled: false) }
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    expect(response).to have_http_status(:unprocessable_content)
    post "/app/sso", params: { email: "pas-une-adresse" }
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "le même sujet chez un autre émetteur n'est jamais la même identité (changement de fournisseur)" do
    sso_login("bea.keller@acme.example", "sub" => "sujet-stable")
    expect(response).to redirect_to("/app")
    first = user
    delete "/app/session"
    other = FakeOidc::Idp.new(name: "nouveau").stub!
    with_tenant(acme) { provider.update!(issuer: other.issuer, client_id: other.client_id, discovery: other.discovery, jwks: other.jwks) }
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    g2 = other.authorize(provider_url, "sub" => "sujet-stable", "groups" => [ "grp-reception" ])
    get "/app/sso/callback", params: { code: g2[:code], state: g2[:state] }
    expect(response).to have_http_status(:unprocessable_content) # le login appartient à l'ancienne identité
    expect([ with_tenant(acme) { SsoIdentity.count }, first.reload.sso? ]).to eq([ 1, true ])
  end

  it "groupes en dépassement (_claim_names) : refus explicite plutôt que des rôles incomplets" do
    sso_login("bea.keller@acme.example", "groups" => nil, "_claim_names" => { "groups" => "src1" })
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("trop de groupes")
  end

  describe "adresse de l'application (G5 INT-09, LOW-2)" do
    it "retour OIDC tiré de l'adresse configurée, jamais de l'en-tête Host" do
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:sso, :app_url).and_return("https://seuil.acme.example")
      post "/app/sso", params: { email: "bea.keller@acme.example" }, headers: { "Host" => "evil.example" }
      expect(Rack::Utils.parse_query(URI(provider_url).query)["redirect_uri"]).to eq("https://seuil.acme.example/app/sso/callback")
    end

    it "en production sans adresse configurée : connexion unique fermée, compte de secours proposé" do
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:sso, :app_url).and_return("")
      allow(Rails.env).to receive(:production?).and_return(true)
      expect(Authentication::SsoUrls.base(ActionDispatch::Request.new("HTTP_HOST" => "evil.example"))).to be_nil
      post "/app/sso", params: { email: "bea.keller@acme.example" }
      expect(response.body).to include("Le fournisseur de connexion ne répond pas").and include('name="session[password]"')
    end
  end

  it "un login d'annuaire déjà porté par un compte SSO : la synchronisation saute la personne, la connexion LDAP est refusée" do
    create(:user, login: "d.favre", source: "sso", ad_guid: nil)
    map_groups!(acme)
    result = CrossTenant::DirectorySync.run(directory: Seuil::Adapters::Directory::Fake.new, force: true, authorized_tenant_ids: :all)
    expect([ result.status, result.counts["conflicts"], User.where(source: "ldap").count ]).to eq([ :synced, 1, result.counts["created"] ])
    post "/app/session", params: { session: { login: "d.favre", password: "acme-demo-password" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(User.find_by(login: "d.favre").source).to eq("sso")
  end

  describe "fournisseur en panne (R1, R2)" do
    it "délai dépassé au jeton : « Le fournisseur de connexion ne répond pas », formulaire du compte de secours présent ; circuit ouvert à 3" do
      WebMock.stub_request(:post, idp.token_endpoint).to_timeout
      3.times { sso_login }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Le fournisseur de connexion ne répond pas").and include('name="session[login]"').and include('name="session[password]"')
      post "/app/sso", params: { email: "bea.keller@acme.example" }
      expect(response).to have_http_status(:unprocessable_content) # circuit ouvert : pas même une redirection
      expect(response.body).to include("Le fournisseur de connexion ne répond pas")
      expect(WebMock).to have_requested(:post, idp.token_endpoint).times(3)
    end

    it "une session ouverte reste valable pendant la panne : aucune revalidation en ligne" do
      sso_login
      WebMock.reset!
      WebMock.stub_request(:any, /#{Regexp.escape(idp.host)}/).to_timeout
      get "/app"
      expect(response).to have_http_status(:ok)
      get "/app/visits", as: :json
      expect(response).to have_http_status(:ok)
      expect(WebMock).not_to have_requested(:any, /#{Regexp.escape(idp.host)}/)
    end

    it "compte de secours TOTP : se connecte pendant la panne, le fournisseur n'est jamais appelé" do
      rescue_user = create(:user, :local, login: "secours", otp_secret: ROTP::Base32.random, otp_enabled_at: Time.current)
      with_tenant(acme) { create(:role_assignment, user: rescue_user, role: admin, source: "manual") }
      WebMock.reset!
      WebMock.stub_request(:any, /#{Regexp.escape(idp.host)}/).to_timeout
      get "/app/session/new"
      expect(response.body).to include('name="session[password]"').and include('data-testid="sso"')
      post "/app/session", params: { session: { login: "secours", password: "mot-de-passe-de-secours-123" } }
      expect(response).to redirect_to("/app/session/otp")
      post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(rescue_user.otp_secret).now }
      expect(response).to redirect_to("/app")
      expect(WebMock).not_to have_requested(:any, /#{Regexp.escape(idp.host)}/)
    end
  end

  it "sous suspension de l'entité (édition Cloud) : connecte un compte existant, refuse d'en créer un nouveau" do
    suspended = Module.new { def self.suspended?(_tenant) = true }
    Seuil::Extensions.register(:billing, suspended)
    sso_login("bea.keller@acme.example", "sub" => "sub-bea-stable")
    expect([ user, AuditEvent.unscoped.where(action: "session.login_failed").last.after_data["reason"] ]).to eq([ nil, "sso_suspended" ])
    expect(I18n.t("app.sessions.failures.sso_suspended", locale: :fr)).to include("aucun nouveau compte")
    Seuil::Extensions.reset!
    sso_login("bea.keller@acme.example", "sub" => "sub-bea-stable")
    expect(user).to be_present
    cookies.delete("seuil_session")
    Seuil::Extensions.register(:billing, suspended)
    sso_login("bea.keller@acme.example", "sub" => "sub-bea-stable")
    expect(response).to redirect_to("/app")
  ensure
    Seuil::Extensions.reset!
  end
end
