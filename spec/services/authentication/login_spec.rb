# frozen_string_literal: true

require "rails_helper"

RSpec.describe Authentication::Login, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:service) { described_class.new(ip: "10.0.0.9", user_agent: "RSpec") }

  before do
    with_tenant(acme) do
      create(:group_role_mapping, group_dn: "cn=Seuil-Reception,ou=groups,dc=acme,dc=example", role: Role.built_in.find_by(key: "reception"))
      create(:group_role_mapping, group_dn: "cn=Seuil-Hosts,ou=groups,dc=acme,dc=example", role: Role.built_in.find_by(key: "host"))
    end
    with_tenant(globex) do
      create(:group_role_mapping, group_dn: "cn=Seuil-Admins,ou=groups,dc=globex,dc=example", role: Role.built_in.find_by(key: "admin"))
    end
  end

  it "connecte un collaborateur de l'annuaire, crée son profil et ses rôles par groupe (INT-01, ADM-09)" do
    result = service.call(login: "A.Martin", password: "acme-demo-password")
    expect(result).to be_success
    user = result.user
    expect(user.ad_guid).to eq("7b1f0c1e-0001-4a1a-9a1a-000000000001")
    expect(user.email).to eq("a.martin@acme.example")
    expect(Session.authenticate(result.token)).to eq(result.session)
    expect(CrossTenant::Authentication.roles_for(user, acme).pluck(:key)).to contain_exactly("reception", "host")
    expect(CrossTenant::Authentication.tenants_for(user)).to eq([ acme ])
    expect(CrossTenant::AuditTrail.global_events.map(&:action)).to include("session.login")
  end

  it "retire les rôles déduits d'un groupe perdu, garde les attributions manuelles" do
    user = service.call(login: "a.martin", password: "acme-demo-password").user
    with_tenant(acme) { create(:role_assignment, user: user, role: Role.built_in.find_by(key: "security"), source: "manual") }
    person = Seuil::Adapters.for(:directory).find_user("a.martin")
    moved = person.with(groups: [ "cn=Seuil-Hosts,ou=groups,dc=acme,dc=example" ])
    Authentication::DirectorySync.new.upsert(moved)
    expect(CrossTenant::Authentication.roles_for(user, acme).pluck(:key)).to contain_exactly("host", "security")
    expect(CrossTenant::AuditTrail.global_events.map(&:action)).to include("session.login")
    with_tenant(acme) { expect(AuditEvent.pluck(:action)).to include("role.revoked") }
  end

  it "refuse un mauvais mot de passe et un compte désactivé, et journalise chaque échec" do
    expect(service.call(login: "a.martin", password: "faux").reason).to eq(:invalid_credentials)
    expect(service.call(login: "e.parti", password: "acme-demo-password").reason).to eq(:account_disabled)
    expect(service.call(login: "", password: "x").reason).to eq(:invalid_credentials)
    expect(CrossTenant::AuditTrail.global_events.count { |e| e.action == "session.login_failed" }).to eq(3)
  end

  it "signale un annuaire indisponible" do
    broken = instance_double(Seuil::Adapters::Directory::Ldap, circuit_key: "directory:ldap:test:389")
    allow(broken).to receive(:authenticate).and_raise(Seuil::Adapters::Directory::Base::Unavailable, "refusé")
    result = described_class.new(directory: broken).call(login: "a.martin", password: "x")
    expect(result.reason).to eq(:directory_unavailable)
  end

  describe "compte local de secours (SECU-03)" do
    let!(:rescue_user) { create(:user, :local, login: "secours", password: "mot-de-passe-de-secours-123") }

    it "exige mot de passe puis TOTP, et accepte un code de secours une seule fois" do
      uri, codes = Authentication::Totp.enable!(rescue_user)
      expect(uri).to start_with("otpauth://totp/Arc%20Seuil:secours?")
      expect(service.call(login: "secours", password: "faux").reason).to eq(:invalid_credentials)
      step = service.call(login: "secours", password: "mot-de-passe-de-secours-123")
      expect(step).to be_otp_required

      code = ROTP::TOTP.new(rescue_user.reload.otp_secret).now
      expect(service.verify_otp(rescue_user, "000000").reason).to eq(:invalid_otp)
      expect(service.verify_otp(rescue_user, code)).to be_success
      expect(service.verify_otp(rescue_user, code).reason).to eq(:invalid_otp) # anti-rejeu

      expect(service.verify_otp(rescue_user, codes.first)).to be_success
      expect(service.verify_otp(rescue_user, codes.first).reason).to eq(:invalid_otp)
    end

    it "refuse un compte local sans TOTP configuré" do
      expect(service.call(login: "secours", password: "mot-de-passe-de-secours-123").reason).to eq(:otp_not_enabled)
    end
  end
end
