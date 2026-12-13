# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-04 (mode affiché du Wi-Fi invité). Revue du 12/11 (T18) : la phrase du jour, sans
# contrôleur, s'affichait « Système réel configuré ». Elle se dit « sans système relié » ; un vrai connecteur reste
# « réel », un factice « simulation ».
RSpec.describe Seuil::Adapters::Wifi::DailyPassphrase do
  it "dit « manual » (sans système relié) pour la phrase du jour, jamais « real »" do
    adapter = described_class.new
    expect([ adapter.mode, adapter.label, adapter.simulated? ]).to eq([ "manual", "daily_passphrase", false ])
  end

  it "garde « simulated » pour le factice" do
    expect(Seuil::Adapters::Wifi::Fake.new.mode).to eq("simulated")
  end
end
