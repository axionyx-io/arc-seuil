# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-10 (Teams simulé : contrat partagé).
RSpec.describe Seuil::Adapters::Teams::Fake do
  let(:adapter) { described_class.new }

  it_behaves_like "un adaptateur Teams"

  it "garde le message en mémoire et se dit simulation" do
    adapter.post(recipient: "d.favre@acme.example", text: "Arrivée")
    expect(described_class.deliveries.last).to include(recipient: "d.favre@acme.example", text: "Arrivée")
    expect(adapter.mode).to eq("simulated")
  end
end
