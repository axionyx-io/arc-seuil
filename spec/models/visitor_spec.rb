# frozen_string_literal: true

require "rails_helper"

RSpec.describe Visitor do
  let(:acme) { create(:tenant, :acme) }

  around { |example| with_tenant(acme) { example.run } }

  it "chiffre les champs personnels en base et retrouve par nom normalisé (SECU-01, §9)" do
    visitor = create(:visitor, first_name: "Émilie", last_name: "Dünner-Roth", company: "Globex SA", email: "e@x.example")
    raw = described_class.connection.select_one("SELECT first_name, last_name, company, email, name_normalized FROM visitors WHERE id = #{visitor.id}")
    expect(raw.values.join).not_to match(/Émilie|Dünner|Globex|e@x/)
    expect(visitor.name_normalized).to eq("dunner roth emilie")
    expect(described_class.with_name("Dunner Roth", "emilie")).to eq([ visitor ])
    expect(described_class.with_name("Dünner-Roth", "Émilie")).to eq([ visitor ])
    expect(described_class.with_name("Dunner", "Emilie")).to be_empty
  end

  it "masque le nom pour le kiosque (KIO-09)" do
    expect(build(:visitor, first_name: "Anne", last_name: "Martin").masked_name).to eq("An… Ma…")
    expect(build(:visitor, first_name: nil, last_name: "Martin").masked_name).to eq("Ma…")
    expect(build(:visitor, first_name: "Li", last_name: "Wu").masked_name).to eq("L… W…") # relecture b08
    expect(build(:visitor, first_name: "Ana", last_name: "Durand", company: "Radium SA").then { [ _1.masked_name, _1.masked_company ] })
      .to eq([ "A… Du…", "Ra…" ])
  end

  it "distingue carnet privé et carnet partagé (VIS-10)" do
    owner = create(:user)
    mine = create(:visitor, owner_user: owner)
    shared = create(:visitor)
    expect(described_class.owned_by(owner)).to eq([ mine ])
    expect(described_class.shared).to eq([ shared ])
  end
end
