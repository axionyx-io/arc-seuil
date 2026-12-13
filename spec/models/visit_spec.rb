# frozen_string_literal: true

require "rails_helper"

RSpec.describe Visit do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  it "n'accepte qu'un site rattaché à son entité (ADM-02)" do
    with_tenant(acme) do
      acme_site = create(:site, tenants: [ acme ])
      foreign_site = create(:site, tenants: [ globex ])
      expect(build(:visit, site: acme_site)).to be_valid
      visit = build(:visit, site: foreign_site)
      expect(visit).not_to be_valid
      expect(visit.errors[:site]).not_to be_empty
    end
  end

  it "refuse un type de visiteur ou un visiteur d'une autre entité (SECU-04)" do
    globex_type = with_tenant(globex) { create(:visitor_type) }
    globex_visitor = with_tenant(globex) { create(:visitor) }
    with_tenant(acme) do
      visit = build(:visit, visitor_type: globex_type)
      expect(visit).not_to be_valid
      expect(visit.errors[:visitor_type_id]).to include("n'appartient pas à l'entité courante")
      link = build(:visit_visitor, visit: create(:visit), visitor: globex_visitor)
      expect(link).not_to be_valid
    end
  end

  it "calcule la fin, filtre par jour dans le fuseau du site et chiffre le motif" do
    with_tenant(acme) do
      visit = create(:visit, scheduled_at: Time.utc(2026, 10, 22, 7, 30), duration_min: 90, purpose: "Audit confidentiel")
      expect(visit.ends_at).to eq(Time.utc(2026, 10, 22, 9, 0))
      expect(described_class.on_day(Date.new(2026, 10, 22), "Europe/Zurich")).to eq([ visit ])
      expect(described_class.on_day(Date.new(2026, 10, 21), "Europe/Zurich")).to be_empty
      raw = described_class.connection.select_value("SELECT purpose FROM visits WHERE id = #{visit.id}")
      expect(raw).not_to include("confidentiel")
    end
  end
end
