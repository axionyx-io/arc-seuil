# frozen_string_literal: true

# Exigences couvertes : hygiène du dépôt (contrôle G10 du 02/12, Axionyx) : un octet NUL écrit par erreur dans un
# fichier source (email_template.rb, 025374a5) fait voir le fichier à git comme un binaire : plus de diff lisible, donc
# plus de relecture. Aucun fichier texte suivi par git ne contient d'octet NUL.
require "rails_helper"

RSpec.describe "Dépôt : aucun octet NUL dans un fichier texte" do # rubocop:disable RSpec/DescribeClass
  # Le conteneur ne voit pas le dépôt git d'un worktree : les fichiers texte sont listés par leurs dossiers.
  let(:roots) { %w[app bin config db docs lib script spec] }
  let(:text) { /\.(rb|rake|erb|vue|ts|js|mjs|json|ya?ml|css|scss|md|tsv|csv|html|txt|sql|sh|mmd)\z/ }

  it "refuse tout octet NUL dans le code, la configuration et la documentation" do
    files = roots.flat_map { |root| Dir.glob("#{root}/**/*", base: Rails.root) }.select { |f| f.match?(text) || f.start_with?("bin/") }
    files += %w[Gemfile Dockerfile compose.yaml package.json]
    expect(files.size).to be > 500
    offenders = files.select { |f| File.file?(Rails.root.join(f)) && File.binread(Rails.root.join(f)).include?("\0") }
    expect(offenders).to eq([])
  end
end
