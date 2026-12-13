# frozen_string_literal: true

require "rails_helper"

RSpec.describe Seuil::Adapters::Directory::Fake do
  let(:adapter) { described_class.new }
  let(:valid_login) { "a.martin" }
  let(:valid_password) { "acme-demo-password" }
  let(:disabled_login) { "e.parti" }
  let(:group_dn) { "cn=Seuil-Reception,ou=groups,dc=acme,dc=example" }

  it_behaves_like "un adaptateur annuaire"

  it "est l'adaptateur par défaut du registre" do
    expect(Seuil::Adapters.for(:directory)).to be_a(described_class)
    expect { Seuil::Adapters.for(:directory, name: "exotique") }.to raise_error(Seuil::Adapters::UnknownAdapter)
    expect { Seuil::Adapters.for(:teleportation) }.to raise_error(Seuil::Adapters::UnknownAdapter)
  end
end
