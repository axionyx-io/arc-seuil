# frozen_string_literal: true

require "rails_helper"

RSpec.describe ColorContrast do
  it "calcule le rapport WCAG 2.1 (valeurs de référence)" do
    expect(described_class.ratio("#000000", "#ffffff")).to eq(21.0)
    expect(described_class.ratio("#ffffff", "#ffffff")).to eq(1.0)
    expect(described_class.ratio("#1f4e79", "#ffffff")).to be > 8
    expect(described_class.ratio("#ffb300", "#ffffff")).to be < 4.5
  end

  # Refonte visuelle 27/11, point 22 : le contrôle porte sur le texte réellement affiché (blanc ou noir, ADR-0027) ; une
  # couleur claire (#ffb300) prend le texte noir et passe ; le refus reste pour une encre sous 4,5:1, message traduit.
  it "fait juger par SiteSettings le texte réellement affiché, avec un message traduit" do
    expect(SiteSettings.load("colors" => { "primary" => "#ffb300" })).to be_valid
    allow(described_class).to receive(:readable_ratio).and_return(3.1)
    settings = SiteSettings.load("colors" => { "primary" => "#ffb300" })
    expect(settings).not_to be_valid
    expect(settings.errors.full_messages.join).to include("Couleur principale : contraste 3.1:1").and include("4.5:1")
    allow(described_class).to receive(:readable_ratio).and_call_original
    expect(SiteSettings.load("colors" => { "primary" => "#1F4E79", "accent" => "#7a3e00" })).to be_valid
    expect(SiteSettings.load("colors" => { "primary" => "red" })).not_to be_valid
    expect(SiteSettings.load("colors" => { "border" => "#000000" })).not_to be_valid
  end
end
