# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13 (décision d'Axionyx du 02/12 19h45, Axionyx : « on va prendre l'option juste de mettre un
# numéro du badge »). Une entité créée sans réglage démarre en mode « numéro » ; une entité existante garde le sien (la
# migration ne change que la valeur par défaut de la colonne : aucune ligne réécrite) ; le schéma de référence le porte.
RSpec.describe Tenant, "#badge_mode" do
  it "réglage « Badges » (V2-13) : crée une nouvelle entité en mode « numéro de badge »" do
    tenant = described_class.create!(name: "Initech SA", slug: "initech")
    expect(tenant.reload.badge_mode).to eq("number")
  end

  it "garde le mode d'une entité existante (aucune ligne réécrite), et le schéma de référence porte le défaut « number »" do
    existing = described_class.create!(name: "Umbrella SA", slug: "umbrella", badge_mode: "exos")
    expect(existing.reload.badge_mode).to eq("exos")
    expect(described_class.columns_hash["badge_mode"].default).to eq("number")
    expect(Rails.root.join("db/structure.sql").read).to include("`badge_mode` varchar(16) NOT NULL DEFAULT 'number'")
  end
end
