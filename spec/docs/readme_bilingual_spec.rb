# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §3.1 (« README (FR/EN) »). Audit de recette du 17/11 : seul le résumé du
# README était bilingue ; installation, pile et documentation en français seulement. Garde : deux README complets,
# README.md en français et README.en.md en anglais (découpage du dépôt public, point 20), liés l'un à l'autre, avec le
# même plan (même suite de niveaux ## et ### ; les titres, traduits, ne sont pas comparés), les mêmes chemins et les
# mêmes commandes.
# Les comptes de démonstration de bin/setup sont dans les deux, chacun avec son rôle, et existent bien.
RSpec.describe "README bilingue (§3.1)", type: :request do
  let(:readmes) { { fr: Rails.root.join("README.md"), en: Rails.root.join("README.en.md") }.transform_values(&:read) }

  def outline(text) = text.scan(/^(\#{2,3}) /).flatten
  def references(text) = text.scan(/`([^`]+)`/).flatten.reject { |ref| ref.include?(" ") }.sort
  def commands(text) = text.scan(/^```bash\n(.*?)^```/m).flatten.flat_map { |block| block.lines.map { |line| line.split("#").first.strip } }

  it "a un README français et un README anglais complets, liés, au même plan, aux mêmes chemins et commandes" do
    expect(readmes[:fr]).to include("[English](README.en.md)")
    expect(readmes[:en]).to include("[Français](README.md)")
    expect(outline(readmes[:fr])).to eq(outline(readmes[:en]))
    # Au moins : sommaire, fonctionnalités, installation, fonctionnement, exploitation, sécurité, développement,
    # contribuer, documentation, licence ; et les sous-sections des fonctionnalités et de l'installation.
    expect(outline(readmes[:fr]).count("##")).to be >= 10
    expect(outline(readmes[:fr]).count("###")).to be >= 6
    expect(references(readmes[:fr])).to eq(references(readmes[:en]))
    expect(commands(readmes[:fr])).to be_present
    expect(commands(readmes[:fr]).map { |c| c.sub(/<[^>]+>/, "<x>") }).to eq(commands(readmes[:en]).map { |c| c.sub(/<[^>]+>/, "<x>") })
  end

  it "donne dans les deux README les comptes de démonstration de bin/setup, ceux de l'annuaire de démonstration" do
    directory = YAML.load_file(Rails.root.join("db/seeds/directory.yml"))
    active = directory["users"].reject { |user| user["disabled"] }.map { |user| user["login"] }
    readmes.each_value do |readme|
      listed = readme.scan(/^\| ([a-z]\.[a-z]+) \|/).flatten
      expect(listed).to match_array(active)
      directory["users"].map { |user| user["password"] }.uniq.each { |password| expect(readme).to include("`#{password}`") }
    end
  end
end
