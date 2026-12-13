# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (brouillon de mise en page par entité et par site ; enregistrer n'est pas publier),
# V2-18 (verrou optimiste : deux éditeurs ne s'écrasent pas en silence).
RSpec.describe KioskLayout do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  it "un brouillon par entité et par site, construit depuis le thème actuel tant qu'il n'est pas enregistré" do
    with_tenant(acme) do
      draft = described_class.draft_for(site.site_tenant_for(acme))
      expect(draft).to be_new_record
      expect(draft.problems).to eq([])
      draft.save!
      expect(described_class.draft_for(site.site_tenant_for(acme))).to eq(draft)
      expect { described_class.create!(site: site, document: KioskLayoutDocument.build) }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  it "refuse d'enregistrer un document qui casserait la tablette, avec le code du problème" do
    with_tenant(acme) do
      doc = KioskLayoutDocument.build
      doc["orientations"]["landscape"]["zones"]["main"].delete("actions")
      layout = described_class.new(site: site, document: doc)
      expect(layout).not_to be_valid
      expect(layout.errors[:document]).to eq([ "missing_required:landscape:actions" ])
    end
  end

  it "deux éditeurs : le second enregistrement sur une version périmée est refusé (verrou optimiste)" do
    with_tenant(acme) do
      layout = create(:kiosk_layout, site: site)
      first = described_class.find(layout.id)
      second = described_class.find(layout.id)
      first.update!(document: KioskLayoutDocument.build(primary: "#1a56a0"))
      expect { second.update!(document: KioskLayoutDocument.build(primary: "#7a1f1f")) }.to raise_error(ActiveRecord::StaleObjectError)
    end
  end
end
