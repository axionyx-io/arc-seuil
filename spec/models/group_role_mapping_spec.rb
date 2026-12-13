# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-09, INT-01 (28/11, lot C) : le DN d'une correspondance est comparé en
# minuscules (clé inchangée : synchronisation, unicité, anti-élévation) mais gardé aussi tel que saisi, pour l'affichage.
RSpec.describe GroupRoleMapping, :roles do
  let(:acme) { create(:tenant, :acme) }

  before { Seuil::Permissions.install_built_in_roles! }

  it "compare en minuscules et garde la casse d'origine pour l'affichage" do
    mapping = with_tenant(acme) { described_class.create!(group_dn: "  CN=Seuil-Admins,OU=Groups,DC=acme  ", role: Role.built_in.find_by!(key: "admin")) }
    expect(mapping).to have_attributes(group_dn: "cn=seuil-admins,ou=groups,dc=acme", group_dn_display: "CN=Seuil-Admins,OU=Groups,DC=acme",
                                       display_dn: "CN=Seuil-Admins,OU=Groups,DC=acme")
    duplicate = with_tenant(acme) { described_class.new(group_dn: "cn=SEUIL-ADMINS,ou=groups,dc=acme", role: mapping.role) }
    expect(duplicate).not_to be_valid # doublon jugé sur la clé en minuscules
  end

  it "se replie sur le DN comparé quand la casse d'origine n'est pas connue (correspondance d'avant)" do
    mapping = with_tenant(acme) { described_class.create!(group_dn: "cn=a,dc=acme", role: Role.built_in.find_by!(key: "admin")) }
    mapping.update_column(:group_dn_display, nil) # rubocop:disable Rails/SkipsModelValidations
    expect(mapping.reload.display_dn).to eq("cn=a,dc=acme")
  end
end
