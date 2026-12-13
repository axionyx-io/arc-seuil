# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09 (réglage de la connexion unique par entité), ADM-09 (anti-élévation), SECU-06
RSpec.describe "Réglage de la connexion unique /app/admin/sso_provider", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:idp) { FakeOidc::Idp.new(name: "acme") }
  let(:actions) { -> { CrossTenant::AuditTrail.events_for(acme).map(&:action) } }
  let(:settings) { { enabled: true, issuer: idp.issuer, client_id: idp.client_id, client_secret: "s3cret-de-l-application", groups_claim: "groups" } }

  before { map_groups!(acme) }

  def sign_in_local(login, role)
    user = create(:user, :local, login: login, password: "mot-de-passe-de-secours-123")
    Authentication::Totp.enable!(user)
    with_tenant(acme) { RoleAssignment.create!(user: user, role: role, source: "manual") }
    post "/app/session", params: { session: { login: login, password: "mot-de-passe-de-secours-123" } }
    post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(user.reload.otp_secret).now }
    expect(response).to have_http_status(:found)
  end

  it "l'administrateur règle le fournisseur ; le secret ne ressort jamais, ni dans la réponse ni dans le journal" do
    sign_in("b.keller")
    get "/app/admin/sso_provider", as: :json
    expect(response.parsed_body).to include("provider" => nil, "can_manage" => true, "redirect_uri" => "http://www.example.com/app/sso/callback")

    patch "/app/admin/sso_provider", params: { sso_provider: settings }, as: :json
    expect(SolidQueue::Job.where(class_name: "OidcMetadataRefreshJob")).to exist
    expect(response).to have_http_status(:ok)
    body = response.parsed_body["provider"]
    expect(body).to include("enabled" => true, "issuer" => idp.issuer, "secret_set" => true)
    expect(response.body).not_to include("s3cret")

    patch "/app/admin/sso_provider", params: { sso_provider: { client_secret: "" } }, as: :json # vide = inchangé
    with_tenant(acme) { expect(SsoProvider.sole.client_secret).to eq("s3cret-de-l-application") }
    events = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "sso.configured" }
    expect(events.map { |e| e.after_data["secret_changed"] }).to eq([ true, false ])
    expect(events.map { |e| e.after_data.to_json + e.before_data.to_json }.join).not_to include("s3cret")
  end

  it "refuse un émetteur non HTTPS ou avec identifiants, et l'activation sans secret" do
    sign_in("b.keller")
    [ "http://login.acme-idp.example/v2.0", "https://user:pw@login.acme-idp.example/v2.0", "pas une url" ].each do |issuer|
      patch "/app/admin/sso_provider", params: { sso_provider: settings.merge(issuer: issuer) }, as: :json
      expect(response).to have_http_status(:unprocessable_content), issuer
    end
    patch "/app/admin/sso_provider", params: { sso_provider: settings.merge(client_secret: nil) }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "anti-élévation : qui gère les rôles sans détenir toutes les permissions lit le réglage mais ne le change pas" do
    manager = with_tenant(acme) { Role.create!(tenant: acme, key: "gestion_roles", name_i18n: { "fr" => "Gestion des rôles" }, permissions: %w[roles.manage]) }
    sign_in_local("gestionnaire", manager)
    get "/app/admin/sso_provider", as: :json
    expect(response.parsed_body).to include("can_manage" => false)
    patch "/app/admin/sso_provider", params: { sso_provider: settings }, as: :json
    expect(response).to have_http_status(:forbidden)
    post "/app/admin/sso_provider/domains", params: { domain: "acme.example" }, as: :json
    expect(response).to have_http_status(:forbidden)
    delete "/app/session"
    sign_in("a.martin") # réception : ni lecture ni écriture
    get "/app/admin/sso_provider", as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it "domaines : enregistrement TXT propre à l'entité, preuve DNS, unicité sur toute l'installation sans dire qui" do
    sign_in("b.keller")
    patch "/app/admin/sso_provider", params: { sso_provider: settings }, as: :json
    post "/app/admin/sso_provider/domains", params: { domain: "Acme.Example." }, as: :json
    expect(response).to have_http_status(:created)
    domain = response.parsed_body
    expect(domain).to include("domain" => "acme.example", "txt_name" => "_arc-seuil.acme.example")
    expect(domain["txt_value"]).to match(/\Aarc-seuil-verification=\h{32}\z/)

    dns = instance_double(Resolv::DNS, :timeouts= => nil, close: nil)
    allow(Resolv::DNS).to receive(:new).and_return(dns)
    allow(dns).to receive(:getresources).and_return([])
    post "/app/admin/sso_provider/domains/#{domain["id"]}/verify", as: :json
    expect(response.parsed_body).to include("reason" => "dns_proof_missing")

    record = instance_double(Resolv::DNS::Resource::IN::TXT, strings: [ domain["txt_value"] ])
    allow(dns).to receive(:getresources).with("_arc-seuil.acme.example", Resolv::DNS::Resource::IN::TXT).and_return([ record ])
    post "/app/admin/sso_provider/domains/#{domain["id"]}/verify", as: :json
    expect([ response.status, actions.call & %w[sso.domain_added sso.domain_verified] ]).to eq([ 200, %w[sso.domain_added sso.domain_verified] ])

    post "/app/admin/sso_provider/domains", params: { domain: "acme.example" }, as: :json
    expect(response.parsed_body).to eq("error" => "invalid", "reason" => "taken")

    # Le jeton d'Acme ne prouve pas le domaine pour Globex, et Globex ne peut pas annoncer le domaine d'Acme.
    globex_provider = with_tenant(globex) { create(:sso_provider) }
    with_tenant(globex) do
      expect(SsoDomain.new(sso_provider: globex_provider, domain: "acme2.example").challenge).not_to eq(domain["txt_value"])
      expect { SsoDomain.create!(sso_provider: globex_provider, domain: "acme.example") }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  it "retirer le fournisseur ferme les sessions ouvertes par lui et journalise" do
    sign_in("b.keller")
    patch "/app/admin/sso_provider", params: { sso_provider: settings }, as: :json
    sso_user = create(:user, login: "bea.keller@acme.example", source: "sso", ad_guid: nil)
    with_tenant(acme) { create(:sso_identity, sso_provider: SsoProvider.sole, user: sso_user) }
    Session.open!(sso_user)
    delete "/app/admin/sso_provider", as: :json
    expect(response).to have_http_status(:no_content)
    expect([ Session.where(user: sso_user).count, with_tenant(acme) { SsoIdentity.count } ]).to eq([ 0, 0 ])
    expect(actions.call).to include("sso.removed")
  end

  it "le réglage d'une autre entité n'est jamais lu ni modifié" do
    with_tenant(globex) { create(:sso_provider, client_id: "client-globex-secret-id") }
    sign_in("b.keller")
    get "/app/admin/sso_provider", as: :json
    expect(response.parsed_body["provider"]).to be_nil
    patch "/app/admin/sso_provider", params: { sso_provider: settings }, as: :json
    with_tenant(globex) { expect(SsoProvider.sole.client_id).to eq("client-globex-secret-id") }
  end
end
