# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-15 (contraste AA du contenu riche, Qa palette fermée), ADR-0030 §1-2 (schéma source unique,
# fichiers dérivés à jour).
RSpec.describe RichText::Schema do
  it "n'offre que des couleurs de texte lisibles sur fond clair (contraste >= 4,5:1 sur blanc)" do
    described_class.colors.each do |key, hex|
      expect(ColorContrast.ratio(hex, ColorContrast::WHITE)).to be >= ColorContrast::AA, "couleur #{key} (#{hex})"
    end
  end

  it "n'offre que des surlignages sur lesquels le texte noir reste lisible" do
    described_class.highlights.each do |key, hex|
      expect(ColorContrast.ratio(ColorContrast::BLACK, hex)).to be >= ColorContrast::AA, "surlignage #{key} (#{hex})"
    end
  end

  it "n'a que des clés sûres pour un nom de classe CSS" do
    keys = described_class.colors.keys + described_class.highlights.keys + described_class.fonts.keys + described_class.sizes.keys
    expect(keys).to all(match(/\A[a-z0-9-]+\z/))
  end

  it "déclare chaque bloc intelligent pour des gabarits d'e-mail existants" do
    templates = described_class.smart_blocks.values.flat_map { |spec| spec.fetch("templates") }.uniq
    expect(templates - EmailTemplate::EDITABLE).to be_empty
  end

  it "ne déclare dans les contextes que des variables connues" do
    described_class.data.fetch("contexts").each_value do |keys|
      expect(keys - described_class.variables.keys).to be_empty
    end
  end

  it "garde rich_text.css et rich_text_schema.json à jour (bin/rails seuil:rich_text:export)" do
    expect(RichText::Stylesheet.fresh?).to be(true), "fichiers dérivés périmés : lancer bin/rails seuil:rich_text:export"
  end
end
