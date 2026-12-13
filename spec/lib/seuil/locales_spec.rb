# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-02 (langues = fichiers de traduction présents). G5 Axionyx de 9f9e0094 (LOW) : un fichier
# parasite de config/locales (traductions d'une gemme, fichier commun) ne devient jamais une langue ; même règle que
# l'interface (app/frontend/lib/locales.spec.ts, localeFromPath).
RSpec.describe Seuil::Locales do
  it "ne retient que les fichiers dont le nom entier est un code de deux lettres, le français d'abord" do
    paths = %w[config/locales/en.yml config/locales/devise.en.yml config/locales/rails.yml config/locales/fr-CH.yml
               config/locales/it.yml config/locales/fr.yml config/locales/de.yml config/locales/EN.yml config/locales/xyz.yml]
    expect(described_class.from_files(paths)).to eq(%i[fr de en it])
  end

  it "donne à l'application les langues des fichiers réellement présents" do
    expect(I18n.available_locales).to eq(described_class.from_files(Dir[Rails.root.join("config/locales/*.yml")]))
    expect(I18n.available_locales.first).to eq(:fr)
  end
end
