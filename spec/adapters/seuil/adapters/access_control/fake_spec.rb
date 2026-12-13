# frozen_string_literal: true

require "rails_helper"

RSpec.describe Seuil::Adapters::AccessControl::Fake do
  let(:adapter) { described_class.new }

  it_behaves_like "un adaptateur de contrôle d'accès"

  it "simule une panne une seule fois (file de reprise, INT-02)" do
    adapter.fail_next!
    expect(adapter).not_to be_healthy
    expect { adapter.create_person(first_name: "A", last_name: "B") }.to raise_error(Seuil::Adapters::AccessControl::Base::Unavailable)
    expect(adapter.create_person(first_name: "A", last_name: "B")).to be_a(Seuil::Adapters::AccessControl::Person)
    expect(adapter.calls.map(&:first)).to eq(%i[create_person create_person])
  end
end
