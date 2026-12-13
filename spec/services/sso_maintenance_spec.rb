# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09 (déprovisionnement des comptes SSO, domaines revérifiés), ADM-09
RSpec.describe SsoMaintenance, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:idp) { FakeOidc::Idp.new(name: "acme") }
  let!(:provider) { configure_oidc!(acme, idp) }
  let(:reception) { Role.built_in.find_by!(key: "reception") }
  let(:admin) { Role.built_in.find_by!(key: "admin") }

  before { Seuil::Permissions.install_built_in_roles! }

  def sso_user(login, last_login_at:, role: reception, manual: nil)
    user = create(:user, login: login, source: "sso", ad_guid: nil)
    with_tenant(acme) do
      create(:sso_identity, sso_provider: provider, user: user, last_login_at: last_login_at)
      RoleAssignment.create!(user: user, role: role, source: "sso_group", ad_group_dn: "oidc:grp")
      RoleAssignment.create!(user: user, role: manual, source: "manual") if manual
    end
    user
  end

  def roles(user) = CrossTenant::Authentication.roles_for(user, acme).map(&:key).sort

  it "retire les rôles des groupes SSO après 30 jours sans connexion, ferme ses sessions, garde les rôles manuels" do
    keeper = create(:user, :local, login: "secours")
    with_tenant(acme) { RoleAssignment.create!(user: keeper, role: admin, source: "manual") }
    gone = sso_user("parti@acme.example", last_login_at: 31.days.ago, manual: Role.built_in.find_by!(key: "host"))
    recent = sso_user("present@acme.example", last_login_at: 2.days.ago)
    Session.open!(gone)
    described_class.run
    expect([ roles(gone), roles(recent), Session.where(user: gone).count ]).to eq([ [ "host" ], [ "reception" ], 0 ])
    expect(with_tenant(acme) { RoleAssignment.where(user: gone).pluck(:source) }).to eq([ "manual" ]) # seule sso_group expire
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("sso.roles_expired")
  end

  it "ne laisse jamais l'entité sans administrateur actif : le dernier garde ses rôles (journalisé)" do
    last_admin = sso_user("admin@acme.example", last_login_at: 90.days.ago, role: admin)
    described_class.run
    event = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "sso.roles_expired" }
    expect([ roles(last_admin), event.after_data["last_admin_kept"] ]).to eq([ [ "admin" ], true ])
  end

  it "domaine prouvé par DNS : relu chaque nuit ; preuve absente plus de 7 jours → à reprouver ; l'opérateur n'est pas relu" do
    dns = with_tenant(acme) { provider.domains.create!(domain: "dns.example", verified_at: 1.year.ago, verified_by: "dns") }
    operator = with_tenant(acme) { provider.domains.find_by!(domain: "acme.example") }
    allow_any_instance_of(SsoDomain).to receive(:dns_proof?).and_return(false) # rubocop:disable RSpec/AnyInstance
    described_class.run
    expect(dns.reload.check_failed_since).to be_present
    travel(8.days) { described_class.run }
    expect([ dns.reload.verified?, operator.reload.verified? ]).to eq([ false, true ])
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("sso.domain_unverified")
  end

  it "une preuve DNS revenue efface l'échec en cours" do
    dns = with_tenant(acme) { provider.domains.create!(domain: "dns.example", verified_at: 1.year.ago, verified_by: "dns", check_failed_since: 3.days.ago) }
    allow_any_instance_of(SsoDomain).to receive(:dns_proof?).and_return(true) # rubocop:disable RSpec/AnyInstance
    described_class.run
    expect([ dns.reload.verified?, dns.check_failed_since ]).to eq([ true, nil ])
  end

  describe "délai de retrait des rôles (G5 INT-09, LOW-6)" do
    it "borné à 7..365 jours : 0, négatif, 1000 ou illisible → 30, signalé invalide ; une valeur juste est gardée" do
      expect([ "0", "-5", "1000", "trente", "", nil, "6", "366" ].map { |raw| Authentication::SsoUrls.role_max_idle_days(raw) })
        .to all(eq([ 30, false ]))
      expect([ "7", "45", "365" ].map { |raw| Authentication::SsoUrls.role_max_idle_days(raw) }).to eq([ [ 7, true ], [ 45, true ], [ 365, true ] ])
    end

    it "« 0 » dans la configuration ne vide rien : la passe applique 30 jours" do
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:sso, :role_max_idle_days).and_return("0")
      recent = sso_user("present@acme.example", last_login_at: 10.days.ago)
      described_class.run
      expect(roles(recent)).to eq([ "reception" ])
    end

    it "avertit au démarrage, dans le journal, quand la valeur est hors bornes, et se tait sinon" do
      logger = instance_double(Logger, warn: nil)
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:sso, :role_max_idle_days).and_return("0")
      expect(Authentication::SsoUrls.warn_if_invalid!(logger)).to be(true)
      expect(logger).to have_received(:warn).with(include("sso.config_invalid", "SEUIL_SSO_ROLE_MAX_IDLE_DAYS", '"used_days":30'))
      allow(Seuil.config).to receive(:dig).with(:sso, :role_max_idle_days).and_return("45")
      expect(Authentication::SsoUrls.warn_if_invalid!(logger)).to be(false)
      expect(File.read(Rails.root.join("config/initializers/sso.rb"))).to include("warn_if_invalid!")
    end
  end

  # Revue sécurité 0ddf6fc LOW-7 (tri des LOW, C7) : délai de grâce des domaines borné comme le délai des rôles.
  describe "délai de grâce des domaines (revue 0ddf6fc, LOW-7)" do
    it "borné à 1..60 jours : 0, négatif, 61 ou illisible → 7, signalé invalide ; une valeur juste est gardée" do
      expect([ "0", "-1", "61", "sept", "", nil ].map { |raw| Authentication::SsoUrls.domain_grace_days(raw) }).to all(eq([ 7, false ]))
      expect([ "1", "14", "60" ].map { |raw| Authentication::SsoUrls.domain_grace_days(raw) }).to eq([ [ 1, true ], [ 14, true ], [ 60, true ] ])
    end

    it "« 0 » dans la configuration ne fait pas reprouver un domaine après un seul échec : la passe applique 7 jours", :aggregate_failures do
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:sso, :domain_recheck_grace_days).and_return("0")
      dns = with_tenant(acme) { provider.domains.create!(domain: "grace.example", verified_at: 1.year.ago, verified_by: "dns", check_failed_since: 2.days.ago) }
      allow_any_instance_of(SsoDomain).to receive(:dns_proof?).and_return(false) # rubocop:disable RSpec/AnyInstance
      described_class.run
      expect(dns.reload.verified?).to be(true)
      logger = instance_double(Logger, warn: nil)
      expect(Authentication::SsoUrls.warn_if_invalid!(logger)).to be(true)
      expect(logger).to have_received(:warn).with(include("SEUIL_SSO_DOMAIN_GRACE_DAYS", '"used_days":7'))
    end
  end
end
