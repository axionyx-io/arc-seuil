# frozen_string_literal: true

require "rails_helper"

RSpec.describe RetentionRule do
  let(:acme) { create(:tenant, :acme) }

  it "installe les règles proposées par le CDC (RGPD-01) de façon idempotente" do
    rules = described_class.install_defaults!(acme)
    expect(rules.map { |r| [ r.data_type, r.days ] }).to include([ "visits", 365 ], [ "photos", 30 ], [ "signatures", 1095 ])
    with_tenant(acme) do
      expect { described_class.install_defaults!(acme) }.not_to change(described_class, :count)
      expect(build(:retention_rule, data_type: "galaxies")).not_to be_valid
    end
  end
end
