# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-12 (numéros au format E.164 avant tout envoi à la passerelle).
RSpec.describe Seuil::Adapters::Sms::PhoneNumber do
  it "ramène les écritures usuelles au format E.164" do
    { "+41 79 123 45 67" => "+41791234567", "0041 79 123 45 67" => "+41791234567", "079 123 45 67" => "+41791234567",
      "(079) 123-45.67" => "+41791234567", "+33 6 12 34 56 78" => "+33612345678", "+49 (0)30 1234567" => "+49301234567" }.each do |raw, e164|
      expect(described_class.e164(raw)).to eq(e164), raw
    end
    expect(described_class.e164("06 12 34 56 78", default_country_code: "33")).to eq("+33612345678")
  end

  it "refuse ce qui n'est pas un numéro joignable" do
    [ nil, "", "abc", "+0412", "1234", "+41 79 123 45 67 89 01 23", "079 123 45 67 ext 2", "0791234567" ].each do |raw|
      expect(described_class.e164(raw, default_country_code: nil)).to be_nil, raw.inspect
    end
  end

  # Exigences couvertes : NOT-07, INT-12 (anti-pompage, fraude IRSF).
  it "ne permet que les indicatifs de la liste : celle de l'entité, sinon celle de la plateforme (CH, LI, FR, DE, IT, AT)" do
    expect(described_class.allowed_codes).to eq(%w[41 423 33 49 39 43])
    expect(described_class.country_allowed?("+41791234567", described_class.allowed_codes)).to be(true)
    expect(described_class.country_allowed?("+88212345678", described_class.allowed_codes)).to be(false)
    expect(described_class.country_allowed?("+33612345678", %w[41 423])).to be(false)
    expect(described_class.country_allowed?("+41791234567", %w[4x 0])).to be(false) # réglage mal formé : rien ne passe
    tenant = Struct.new(:settings).new({ "sms_country_codes" => %w[33] })
    expect(described_class.sendable("+41 79 123 45 67", tenant)).to be_nil
    expect(described_class.sendable("+33 6 12 34 56 78", tenant)).to eq("+33612345678")
    expect(described_class.sendable("079 123 45 67", nil)).to eq("+41791234567")
  end

  # Numéro rappelé au visiteur, masqué (indicatif et deux derniers chiffres), jamais en clair.
  it "masque un numéro : indicatif et deux derniers chiffres seulement" do
    codes = described_class.allowed_codes
    expect(described_class.masked("+41791234567", codes)).to eq("+41 •• ••• •• 67")
    expect(described_class.masked("+423791234567", codes)).to eq("+423 •• ••• •• 67")
    expect(described_class.masked("+33612345678", codes)).to eq("+33 •• ••• •• 78")
    expect(described_class.masked("+4915112345678", codes)).to eq("+49 ••• ••• ••• 78")
    expect([ described_class.masked(nil), described_class.masked("079 123 45 67") ]).to eq([ nil, nil ])
  end
end
