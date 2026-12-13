# frozen_string_literal: true

require "rails_helper"

RSpec.describe CrossTenant::Authentication do
  it "liste les entités d'un utilisateur et ses rôles par entité", :roles do
    acme = create(:tenant, :acme)
    globex = create(:tenant, :globex)
    inactive = create(:tenant, active: false)
    user = create(:user)
    with_tenant(acme) { create(:role_assignment, user: user, role: Role.built_in.find_by(key: "reception")) }
    with_tenant(inactive) { create(:role_assignment, user: user, role: Role.built_in.find_by(key: "host")) }
    with_tenant(globex) { create(:role_assignment, user: create(:user), role: Role.built_in.find_by(key: "admin")) }

    expect(described_class.tenants_for(user)).to eq([ acme ])
    expect(described_class.roles_for(user, acme).pluck(:key)).to eq([ "reception" ])
    expect(described_class.roles_for(user, globex)).to be_empty
    expect(described_class.tenants_for(nil)).to be_empty
  end
end
