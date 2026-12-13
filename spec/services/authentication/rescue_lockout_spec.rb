# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-08 (verrouillage durable du compte local de secours, décision d'Axionyx du 16/11 19h06),
# SECU-03 (compte de secours avec TOTP), SECU-06 (verrouillage journalisé). Contre-épreuve : sur 5ee848c0, aucun
# compteur, le compte n'est jamais verrouillé et ces exemples échouent.
RSpec.describe "Verrouillage du compte de secours à la connexion (SECU-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:service) { Authentication::Login.new(ip: "10.0.0.9", user_agent: "RSpec") }
  let(:password) { "mot-de-passe-de-secours-123" }
  let!(:rescue_user) { create(:user, :local, login: "secours", email: "secours@acme.example", password: password) }
  let!(:other_admin) { create(:user, login: "admin.deux", email: "admin.deux@acme.example") }

  before do
    Seuil::Permissions.install_built_in_roles!
    Authentication::Totp.enable!(rescue_user)
    with_tenant(acme) do
      admin = Role.built_in.find_by!(key: "admin")
      create(:role_assignment, user: rescue_user, role: admin, source: "manual")
      create(:role_assignment, user: other_admin, role: admin, source: "manual")
    end
  end

  def wrong_password = service.call(login: "secours", password: "faux-mot-de-passe")
  def otp_now = ROTP::TOTP.new(rescue_user.reload.otp_secret).now
  def events(action) = CrossTenant::AuditTrail.global_events.select { |e| e.action == action }
  def alerts = with_tenant(acme) { Notification.where(template: "admin_mailer.rescue_locked").to_a }

  it "ne verrouille pas après 9 échecs : le bon mot de passe passe encore à l'étape TOTP" do
    9.times { expect(wrong_password.reason).to eq(:invalid_credentials) }
    expect(rescue_user.reload).to have_attributes(failed_logins: 9, locked_at: nil)
    expect(service.call(login: "secours", password: password)).to be_otp_required
    expect(events("rescue_account.locked")).to be_empty
  end

  it "verrouille au 10e échec : le bon mot de passe reçoit alors la réponse d'un mot de passe faux, journalisée « verrouillé »" do
    10.times { wrong_password }
    expect(rescue_user.reload.locked_at).to be_present
    expect(service.call(login: "secours", password: password).reason).to eq(:invalid_credentials)
    expect(events("session.login_failed").last.after_data).to eq("reason" => "account_locked")
    locked = events("rescue_account.locked")
    expect(locked.size).to eq(1)
    expect(locked.first.after_data).to eq("failed_logins" => 10)
    expect(locked.first.actor_label).to eq("secours")
  end

  it "compte les codes TOTP faux avec les mots de passe faux, et refuse un bon code une fois verrouillé" do
    5.times { wrong_password }
    expect(service.call(login: "secours", password: password)).to be_otp_required
    5.times { expect(service.verify_otp(rescue_user.reload, "000000").reason).to eq(:invalid_otp) }
    expect(rescue_user.reload.locked_at).to be_present
    expect(service.verify_otp(rescue_user.reload, otp_now).reason).to eq(:invalid_otp)
    expect(events("session.login_failed").last.after_data).to eq("reason" => "account_locked")
  end

  it "remet le compteur à zéro après une connexion réussie (mot de passe ET code), pas après le seul mot de passe" do
    9.times { wrong_password }
    expect(service.call(login: "secours", password: password)).to be_otp_required
    expect(rescue_user.reload.failed_logins).to eq(9)
    expect(service.verify_otp(rescue_user.reload, otp_now)).to be_success
    expect(rescue_user.reload.failed_logins).to eq(0)
    9.times { wrong_password }
    expect(rescue_user.reload.locked_at).to be_nil
  end

  it "prévient par e-mail les AUTRES administrateurs de l'entité, jamais le compte verrouillé, une seule fois" do
    12.times { wrong_password }
    expect(alerts.map(&:recipient)).to eq([ "admin.deux@acme.example" ])
  end

  it "ne verrouille jamais un compte de l'annuaire, même après 15 mots de passe faux" do
    with_tenant(acme) { create(:group_role_mapping, group_dn: "cn=Seuil-Reception,ou=groups,dc=acme,dc=example", role: Role.built_in.find_by!(key: "reception")) }
    expect(service.call(login: "a.martin", password: "acme-demo-password")).to be_success
    15.times { expect(service.call(login: "a.martin", password: "faux").reason).to eq(:invalid_credentials) }
    user = User.find_by!(login: "a.martin")
    expect(user).to have_attributes(failed_logins: 0, locked_at: nil)
    expect(user).not_to be_locked
    expect(service.call(login: "a.martin", password: "acme-demo-password")).to be_success
    expect(events("rescue_account.locked")).to be_empty
  end

  it "laisse un compte de l'annuaire hors verrou même si ses colonnes étaient remplies" do
    user = create(:user, login: "ldap.user", locked_at: Time.current, failed_logins: 10)
    expect(user).not_to be_locked
    expect(user.register_failed_login!).to be(false)
  end
end
