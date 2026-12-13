# frozen_string_literal: true

require "rails_helper"

# État des intégrations (INT-02) : une simulation n'est jamais présentée comme un système réel relié.
RSpec.describe "État des intégrations", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "dit « simulation » pour chaque factice et ne compte comme réel ni un badge simulé ni un contrat non vérifié" do
    site = create(:site, tenants: [ acme ])
    with_tenant(acme) do
      check_in = create(:check_in, visit: create(:visit, site: site), site: site)
      create(:badge, check_in: check_in, adapter: "fake", sync_state: "issued", issued_at: Time.current)
      create(:badge, check_in: check_in, adapter: "exos-simulator", sync_state: "deactivated", issued_at: Time.current, deactivated_at: Time.current)
      create(:badge, check_in: check_in, adapter: "exos-unverified", sync_state: "issued", issued_at: Time.current) # contrat supposé
    end
    sign_in("b.keller")
    get "/app/admin/integrations", as: :json
    rows = response.parsed_body["integrations"].index_by { |row| row["domain"] }
    expect(rows["access_control"]).to include("adapter" => "fake", "simulated" => true, "mode" => "simulated")
    expect(rows["printing"]).to include("adapter" => "browser", "simulated" => false, "mode" => "real")
    expect(rows["sms"]).to include("account" => "platform") # INT-12 : compte qui envoie les SMS (revue 9c594d1, LOW)
    expect(rows["access_control"]).not_to have_key("account")
    acme.update!(sms_gateway_credentials: { "account" => "AC1", "token" => "t", "sender" => "+41215550000" })
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body["integrations"].find { |row| row["domain"] == "sms" }).to include("account" => "tenant")
    expect(response.parsed_body["access_control"]).to include("last_real_issue_at" => nil, "last_real_revoke_at" => nil)
  end

  # INT-02, REC-06, §7.5 (tour du CDC du 28/11, lot B) : en démonstration, « dernier badge émis : aucun » juste après une
  # émission simulée (le compteur ne regardait que les badges réels) ; l'activité simulée est rendue à part, jamais comme réelle.
  it "rend la dernière émission et le dernier retrait SIMULÉS à part des réels" do
    site = create(:site, tenants: [ acme ])
    issued = 3.minutes.ago.change(usec: 0)
    with_tenant(acme) do
      check_in = create(:check_in, visit: create(:visit, site: site), site: site)
      create(:badge, check_in: check_in, adapter: "fake", sync_state: "issued", issued_at: issued)
      create(:badge, check_in: check_in, adapter: "exos-unverified", sync_state: "issued", issued_at: 1.minute.ago) # ni réel, ni simulé
    end
    sign_in("b.keller")
    get "/app/admin/integrations", as: :json
    activity = response.parsed_body["access_control"]
    expect(activity).to include("last_real_issue_at" => nil, "last_simulated_revoke_at" => nil)
    expect(Time.iso8601(activity["last_simulated_issue_at"])).to eq(issued)
  end

  # Résilience (panne Microsoft 365 du 12-13/11/2026) : l'administrateur voit AVANT la panne s'il pourra encore se
  # connecter (compte de secours TOTP), prévenir les hôtes (transport de secours) et trouver les hôtes (copie locale).
  it "montre la préparation au mode dégradé : comptes de secours (nombre seulement), secours e-mail, copie de l'annuaire" do
    sign_in("b.keller")
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body["resilience"]).to eq("rescue_accounts" => 0, "messaging_fallback" => nil,
                                                     "directory_mirror_synced_at" => User.find_by!(login: "b.keller").last_synced_at.as_json,
                                                     "smtp_auth" => { "state" => "ok", "last_refused_at" => nil })
    rescue_user = create(:user, :local, login: "secours", password: "mot-de-passe-de-secours-123")
    Authentication::Totp.enable!(rescue_user)
    with_tenant(acme) { RoleAssignment.create!(user: rescue_user, role: Role.built_in.find_by!(key: "security"), source: "manual") }
    no_otp = create(:user, :local, login: "sans-totp", password: "mot-de-passe-de-secours-123")
    with_tenant(acme) { RoleAssignment.create!(user: no_otp, role: Role.built_in.find_by!(key: "admin"), source: "manual") }
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging_fallback).and_return("smtp")
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body["resilience"]).to include("rescue_accounts" => 1, "messaging_fallback" => "smtp")
    expect(response.body).not_to include("secours")
  end

  it "est réservé à l'administrateur" do
    sign_in("a.martin")
    get "/app/admin/integrations", as: :json
    expect(response).to have_http_status(:forbidden)
  end

  # LOW Axionyx (G5 2d93bdd) : identifiants SMTP refusés visibles sur l'écran, date seulement, jamais l'identifiant.
  it "relais SMTP aux identifiants refusés : « misconfigured » et date du refus, levé par un e-mail reparti par SMTP" do
    refused_at = with_tenant(acme) do
      Seuil::Audit.record("messaging.misconfigured", actor: "messaging", after: { "transport" => "smtp", "code" => "535" })
      AuditEvent.where(action: "messaging.misconfigured").sole.occurred_at
    end
    sign_in("b.keller")
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body.dig("resilience", "smtp_auth")).to eq("state" => "misconfigured", "last_refused_at" => refused_at.as_json)
    with_tenant(acme) { Seuil::Audit.record("notification.sent", actor: "messaging", after: { "template" => "visitor_mailer.invitation", "transport" => "microsoft365" }) }
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body.dig("resilience", "smtp_auth", "state")).to eq("misconfigured") # parti par un autre transport
    with_tenant(acme) { Seuil::Audit.record("notification.sent", actor: "messaging", after: { "template" => "visitor_mailer.invitation", "transport" => "smtp" }) }
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body.dig("resilience", "smtp_auth", "state")).to eq("ok")
  end

  it "le refus SMTP d'une autre entité n'apparaît jamais" do
    globex = create(:tenant, :globex)
    with_tenant(globex) { Seuil::Audit.record("messaging.misconfigured", actor: "messaging", after: { "transport" => "smtp", "code" => "535" }) }
    sign_in("b.keller")
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body.dig("resilience", "smtp_auth")).to eq("state" => "ok", "last_refused_at" => nil)
  end
end
