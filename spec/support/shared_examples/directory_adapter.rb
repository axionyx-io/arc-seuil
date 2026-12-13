# frozen_string_literal: true

# Contrat de l'adaptateur annuaire (ADR-0011) : exécuté contre le factice et contre LDAP (CI, recette).
# Le groupe hôte fournit : adapter, valid_login, valid_password, disabled_login, group_dn (groupe de valid_login).
RSpec.shared_examples "un adaptateur annuaire" do
  it "authentifie un collaborateur avec le bon mot de passe et rend une Person complète" do
    person = adapter.authenticate(valid_login, valid_password)
    expect(person).to be_a(Seuil::Adapters::Directory::Person)
    expect(person.login).to eq(valid_login)
    expect(person.guid).to be_present
    expect(person.name).to be_present
    expect(person.active).to be(true)
    expect(person).to be_member_of(group_dn)
  end

  it "refuse un mauvais mot de passe, un mot de passe vide et un login inconnu" do
    expect(adapter.authenticate(valid_login, "faux-#{valid_password}")).to be_nil
    expect(adapter.authenticate(valid_login, "")).to be_nil
    expect(adapter.authenticate("personne.inconnue", valid_password)).to be_nil
  end

  it "signale un compte désactivé par AccountDisabled, quel que soit le mot de passe" do
    expect { adapter.authenticate(disabled_login, valid_password) }
      .to raise_error(Seuil::Adapters::Directory::Base::AccountDisabled)
    expect { adapter.authenticate(disabled_login, "faux-#{valid_password}") }
      .to raise_error(Seuil::Adapters::Directory::Base::AccountDisabled)
    expect(adapter.find_user(disabled_login)&.active).to be(false)
  end

  it "retrouve par login, cherche à partir de 3 caractères et n'expose que les actifs" do
    expect(adapter.find_user(valid_login.upcase)&.login).to eq(valid_login)
    expect(adapter.find_user("personne.inconnue")).to be_nil
    expect(adapter.search_users("ab")).to eq([])
    results = adapter.search_users(valid_login.first(4))
    expect(results.map(&:login)).to include(valid_login)
    expect(results.map(&:active).uniq).to eq([ true ])
  end

  it "itère sur l'annuaire et répond à la sonde de santé" do
    logins = []
    adapter.each_user { |p| logins << p.login }
    expect(logins).to include(valid_login, disabled_login)
    expect(adapter).to be_healthy
  end
end
