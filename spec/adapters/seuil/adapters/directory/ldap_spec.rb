# frozen_string_literal: true

require "rails_helper"
require "socket"

# Contrat de l'adaptateur annuaire contre un vrai serveur LDAP : OpenLDAP du compose en CI (profil `ldap`,
# saveur openldap) ou Samba AD de recette (saveur active_directory, quand .env pointe dessus via
# `bin/recette-ad apply`). Les attentes suivent la saveur configurée. Ignoré si aucun serveur n'est joignable.
RSpec.describe Seuil::Adapters::Directory::Ldap, :ldap do
  def ldap_reachable?(host, port)
    Socket.tcp(host, port, connect_timeout: 2, &:close)
    true
  rescue StandardError
    false
  end

  let(:config) { Seuil.config[:ldap] }
  let(:adapter) { described_class.new(config: config) }
  let(:valid_login) { "a.martin" }
  let(:active_directory?) { config[:flavor].to_s == "active_directory" }
  let(:valid_password) do
    active_directory? ? ENV.fetch("SAMBA_USER_PASSWORD", "Acme-demo-password-1") : ENV.fetch("LDAP_USER_PASSWORD", "acme-demo-password")
  end
  let(:disabled_login) { "e.parti" }
  let(:groups_ou) { active_directory? ? "ou=seuil" : "ou=groups" }
  let(:group_dn) { "cn=Seuil-Reception,#{groups_ou},dc=acme,dc=example" }

  before do
    skip "aucun serveur LDAP sur #{config[:host]}:#{config[:port]}" unless ldap_reachable?(config[:host], config[:port])
  end

  it_behaves_like "un adaptateur annuaire"

  it "lit entryUUID/objectGUID comme identifiant stable et les groupes memberOf" do
    person = adapter.find_user("d.favre")
    expect(person.guid).to match(/\A[0-9a-f-]{36}\z/)
    expect(person.groups).to include("cn=seuil-hosts,#{groups_ou},dc=acme,dc=example")
  end

  it "lit le responsable et les groupes de la seconde entité (annuaire OpenLDAP de la CI)" do
    skip "propre à l'annuaire OpenLDAP de la CI (manager, ou=groups-globex)" if active_directory?
    expect(adapter.find_user("d.favre").manager_login).to eq("b.keller")
    expect(adapter.find_user("h.rochat").groups).to include("cn=seuil-reception,ou=groups-globex,dc=acme,dc=example")
  end

  it "connecte un utilisateur de bout en bout par Authentication::Login avec rôles par groupe", :roles do
    acme = create(:tenant, :acme)
    with_tenant(acme) { create(:group_role_mapping, group_dn: group_dn, role: Role.built_in.find_by!(key: "reception")) }
    result = Authentication::Login.new(directory: adapter).call(login: valid_login, password: valid_password)
    expect(result).to be_success
    expect(result.user.ad_guid).to match(/\A[0-9a-f-]{36}\z/)
    expect(CrossTenant::Authentication.roles_for(result.user, acme).pluck(:key)).to eq([ "reception" ])
    expect(Authentication::Login.new(directory: adapter).call(login: disabled_login, password: valid_password).reason).to eq(:account_disabled)
  end

  it "synchronise tout l'annuaire (INT-01) : comptes créés, responsable relié, désactivé jamais projeté, sorti désactivé", :roles do
    gone = create(:user, login: "z.sorti", ad_guid: SecureRandom.uuid)
    result = CrossTenant::DirectorySync.run(directory: adapter, force: true, authorized_tenant_ids: :all) # seul compte actif : garde-fou
    expect(result.status).to eq(:synced)
    expect(User.find_by!(login: valid_login).ad_guid).to match(/\A[0-9a-f-]{36}\z/)
    expect(User.find_by(login: disabled_login)).to be_nil
    expect(gone.reload.active).to be(false)
    expect(User.find_by!(login: "d.favre").manager&.login).to eq("b.keller") unless active_directory?
  end
end
