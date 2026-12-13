# frozen_string_literal: true

require "rails_helper"

RSpec.describe Authentication::DirectorySync, :roles do
  let(:person) do
    Seuil::Adapters::Directory::Person.new(guid: "0181d0c9-real-guid", login: "a.martin", name: "Anne Martin",
                                           email: "a.martin@acme.example", groups: [])
  end

  it "crée l'utilisateur à partir de l'annuaire quand ni le GUID ni le login n'existent" do
    user = described_class.new.upsert(person)
    expect(user).to be_persisted
    expect(user.ad_guid).to eq("0181d0c9-real-guid")
    expect(user.source).to eq("ldap")
  end

  it "rattrape une création concurrente (même personne créée entre la lecture et l'écriture) sans erreur ni doublon (PERF-01)" do
    original_new = User.method(:new)
    allow(User).to receive(:new) do |*args, **kwargs|
      allow(User).to receive(:new).and_call_original
      # L'autre transaction crée la fiche juste après notre lecture : notre INSERT heurtera l'index unique.
      User.create!(ad_guid: person.guid, login: person.login, name: "Anne Martin", source: "ldap")
      original_new.call(*args, **kwargs)
    end
    user = described_class.new.upsert(person)
    expect(user).to be_persisted
    expect(User.where(login: "a.martin").count).to eq(1)
  end

  it "retrouve l'utilisateur par GUID même si son login a changé dans l'annuaire" do
    existing = User.create!(ad_guid: "0181d0c9-real-guid", login: "ancien.login", name: "Anne", source: "ldap")
    user = described_class.new.upsert(person)
    expect(user.id).to eq(existing.id)
    expect(user.reload.login).to eq("a.martin")
  end

  it "rattache au GUID réel un utilisateur d'annuaire seedé avec un GUID fictif et journalise (recette AD)" do
    seeded = User.create!(ad_guid: "7b1f0c1e-0001-4a1a-9a1a-000000000001", login: "a.martin", name: "Anne Martin", source: "ldap")
    user = described_class.new.upsert(person)
    expect(user.id).to eq(seeded.id)
    expect(user.reload.ad_guid).to eq("0181d0c9-real-guid")
    event = CrossTenant::AuditTrail.global_events.find { |e| e.action == "user.relinked" }
    expect(event).to be_present
    expect(event.before_data).to eq("ad_guid" => "7b1f0c1e-0001-4a1a-9a1a-000000000001")
  end

  it "ne rattache jamais un compte local de secours portant le même login (collision signalée)" do
    User.create!(login: "a.martin", name: "Secours", source: "local", password: "Un-mot-de-passe-long-1")
    # Collision nommée (revue sécurité 0ddf6fc, LOW-5) : la synchronisation saute la personne au lieu de s'arrêter.
    expect { described_class.new.upsert(person) }.to raise_error(described_class::LoginTaken)
    expect(User.find_by!(login: "a.martin").source).to eq("local")
  end

  it "conserve un rôle déjà déduit d'un autre groupe quand le même rôle vient d'un nouveau DN (seed → AD réel)" do
    acme = create(:tenant, :acme)
    reception = Role.built_in.find_by!(key: "reception")
    seeded = User.create!(ad_guid: "7b1f0c1e-0001-4a1a-9a1a-000000000001", login: "a.martin", name: "Anne Martin", source: "ldap")
    with_tenant(acme) do
      RoleAssignment.create!(user: seeded, role: reception, source: "ad_group", ad_group_dn: "cn=seuil-reception,ou=groups,dc=acme,dc=example")
      GroupRoleMapping.create!(group_dn: "cn=seuil-reception,ou=seuil,dc=acme,dc=example", role: reception)
    end
    described_class.new.upsert(person.with(groups: [ "CN=Seuil-Reception,OU=Seuil,DC=acme,DC=example" ]))
    with_tenant(acme) do
      assignments = RoleAssignment.where(user: seeded).to_a
      expect(assignments.map { |a| a.role.key }).to eq([ "reception" ])
      expect(assignments.first.ad_group_dn).to eq("cn=seuil-reception,ou=seuil,dc=acme,dc=example")
    end
  end
end
