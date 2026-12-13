# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16, ADM-09. (ordre d'Axionyx du 28/11, lot C) : la liste des rôles signale
# un rôle qui porte « Approuver les visites » sans AUCUN membre joignable (compte sans adresse, ou désactivé) ; un rôle
# sans ce droit ne l'est jamais ; un seul membre actif avec adresse suffit.
RSpec.describe "Rôles : rôle d'approbation sans membre joignable (VIS-16)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    %w[b.keller a.martin c.rossi].each { |login| sign_in(login) && delete("/app/session") }
  end

  def flag(key)
    get "/app/admin/roles", as: :json
    response.parsed_body["roles"].find { |r| r["key"] == key }["approvers_unreachable"]
  end

  def role!(key, permissions, members)
    with_tenant(acme) do
      role = create(:role, tenant: acme, key: key, permissions: permissions)
      members.each { |login| create(:role_assignment, user: User.find_by!(login: login), role: role) }
    end
  end

  it "signale le rôle d'approbation dont aucun membre n'est actif avec une adresse" do
    User.find_by!(login: "a.martin").update_columns(email: nil) # rubocop:disable Rails/SkipsModelValidations
    role!("sans_adresse", [ Seuil::Permissions::VISITS_APPROVE ], %w[a.martin])
    role!("joignable", [ Seuil::Permissions::VISITS_APPROVE ], %w[a.martin c.rossi])
    role!("lecture", [ Seuil::Permissions::VISITS_READ_OWN ], %w[a.martin])
    sign_in("b.keller")
    expect([ flag("sans_adresse"), flag("joignable"), flag("lecture") ]).to eq([ true, false, false ])
    User.find_by!(login: "c.rossi").update_columns(active: false) # rubocop:disable Rails/SkipsModelValidations
    expect(flag("joignable")).to be(true) # désactivé : plus joignable
  end
end
