# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes (tableau de recette du lot 2) : URG-01, URG-05.

# Périmètre de la liste d'urgence (Q-L2-2, G5 PC3) : tout le site seulement pendant une évacuation ouverte et pour
# evacuation.manage ; un rôle d'export seul, ou une évacuation terminée, ramènent la liste à l'entité courante.
RSpec.describe CrossTenant::Emergency, ".roster" do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, tenants: [ acme, globex ]) }

  def context(*permissions)
    user = create(:user)
    instance_double(AuthContext, tenant: acme, user: user).tap do |ctx|
      allow(ctx).to receive(:any?) { |*asked| asked.intersect?(permissions) }
      allow(ctx).to receive(:can?) { |asked| permissions.include?(asked) } # registre partagé (audit neutre du 26/11)
    end
  end

  def names(rows) = rows.map(&:visitor_name).join(" ")

  before do
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, arrived_at: 3.hours.ago, visitor: create(:visitor, last_name: "Curie")) }
    with_tenant(globex) { create(:check_in, visit: create(:visit, site: hall), site: hall, arrived_at: 3.hours.ago, visitor: create(:visitor, last_name: "Planck")) }
  end

  it "donne tout le site à evacuation.manage pendant une évacuation ouverte" do
    evacuation = with_tenant(globex) { create(:evacuation, site: hall) }
    expect(names(described_class.roster(hall, context(Seuil::Permissions::EVACUATION_MANAGE), evacuation: evacuation))).to include("Curie", "Planck")
  end

  it "laisse un rôle d'export seul (export.emergency, export.all) dans son entité, même pendant une évacuation" do
    evacuation = with_tenant(globex) { create(:evacuation, site: hall) }
    [ Seuil::Permissions::EXPORT_EMERGENCY, Seuil::Permissions::EXPORT_ALL ].each do |permission|
      rows = described_class.roster(hall, context(permission), evacuation: evacuation)
      expect(names(rows)).to include("Curie")
      expect(names(rows)).not_to include("Planck")
    end
  end

  it "ramène une évacuation terminée à l'entité courante" do
    evacuation = with_tenant(acme) { create(:evacuation, site: hall, started_at: 2.hours.ago, ended_at: 1.hour.ago) }
    rows = described_class.roster(hall, context(Seuil::Permissions::EVACUATION_MANAGE), evacuation: evacuation)
    expect(names(rows)).to include("Curie")
    expect(names(rows)).not_to include("Planck")
  end
end
