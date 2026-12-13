# frozen_string_literal: true

require "rails_helper"

RSpec.describe Role, :roles do
  it "installe les quatre rôles intégrés selon la matrice du CDC §4.1" do
    expect(described_class.built_in.pluck(:key)).to contain_exactly("admin", "reception", "security", "host")
    expect(described_class.built_in.find_by(key: "admin").permissions).to match_array(Seuil::Permissions::ALL - [ Seuil::Permissions::VISITORS_READ_ALL ]) # ADR-0024
    reception = described_class.built_in.find_by(key: "reception")
    expect(reception).to be_permission(Seuil::Permissions::VISITS_CREATE_ANY)
    expect(reception).not_to be_permission(Seuil::Permissions::SETTINGS_MANAGE)
    host = described_class.built_in.find_by(key: "host")
    expect(host.permissions).to contain_exactly("visits.read_own", "visits.create_own", "presence.read_own")
    expect(described_class.built_in.find_by(key: "security")).to be_permission("watchlist.manage")
  end

  it "est idempotent" do
    expect { Seuil::Permissions.install_built_in_roles! }.not_to change(described_class, :count)
  end

  it "refuse une permission inconnue et un rôle d'une autre entité" do
    expect(build(:role, permissions: [ "visits.read_own", "galaxy.rule" ])).not_to be_valid
    acme = create(:tenant, :acme)
    globex = create(:tenant, :globex)
    globex_role = create(:role, tenant: globex)
    with_tenant(acme) do
      assignment = build(:role_assignment, role: globex_role, tenant: acme)
      expect(assignment).not_to be_valid
      expect(build(:role_assignment, role: described_class.built_in.find_by(key: "host"), tenant: acme)).to be_valid
    end
  end

  it "traduit son nom" do
    expect(described_class.built_in.find_by(key: "reception").name(:de)).to eq("Empfang")
  end
end
