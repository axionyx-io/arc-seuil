# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, V2-14 : supprimer un type le RETIRE ; sa ligne n'est
# effacée que si aucune publication, visite (invitation comprise) ni statistique ne le cite.
RSpec.describe VisitorType do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let!(:type) { with_tenant(acme) { create(:visitor_type, key: "auditor", name_i18n: { "fr" => "Auditeur" }) } }

  def purge! = with_tenant(acme) { described_class.purge_retired! }
  def kept? = with_tenant(acme) { described_class.exists?(type.id) }

  it "efface un type retiré que rien ne cite" do
    with_tenant(acme) { type.retire! }
    expect(purge!).to eq(1)
    expect(kept?).to be(false)
  end

  it "garde un type cité par une publication, même remplacée" do
    KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
    with_tenant(acme) { type.retire! }
    KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
    expect(purge!).to eq(0)
    expect(kept?).to be(true)
  end

  it "garde un type cité par une visite ou une statistique" do
    with_tenant(acme) do
      create(:visit, visitor_type: type, site: site)
      type.retire!
    end
    expect(purge!).to eq(0)
    expect(kept?).to be(true)
  end

  it "n'efface jamais un type non retiré" do
    expect(purge!).to eq(0)
    expect(kept?).to be(true)
  end

  it "permet de recréer un type du même nom et du même identifiant, jamais deux actifs (base comprise)" do
    with_tenant(acme) do
      type.retire!
      again = create(:visitor_type, key: "auditor", name_i18n: { "fr" => "Auditeur" })
      expect(described_class.active.where(key: "auditor")).to eq([ again ])
      twin = build(:visitor_type, key: "auditor")
      expect(twin).not_to be_valid
      expect { twin.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end
end
