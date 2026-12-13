# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-02 (langues), CDC §7.5. Contrôle d'Axionyx du 28/11 (19h33) : « Terminal aktiviert » au
# Journal, alors que l'interface allemande nomme la borne « Kiosk » (écran, menu, aide). Un seul terme, côté serveur
# (e-mails, journal, export) comme côté écran. Étendue le 28/11 (23h18, « Ankunft am Terminal abgelehnt » passé) à
# TOUTES les sources de texte allemand : traductions Rails et Vue (aide comprise), catalogue du Journal, gabarits des
# e-mails et des pages, pages publiques, jeux de données (textes des sites en allemand).
RSpec.describe "Terme allemand de la borne" do
  SOURCES = [ # rubocop:disable RSpec/LeakyConstantDeclaration,Lint/ConstantDefinitionInBlock
    "config/locales/de.yml", "app/frontend/locales/de.json", "app/frontend/app/audit_catalog.json",
    "app/views/**/*.{erb,haml,text,html}", "public/*.html", "db/seeds/**/*.{rb,yml}", "lib/seuil/**/*.rb"
  ].freeze

  it "ne dit jamais « Terminal » dans un texte allemand" do
    files = SOURCES.flat_map { |pattern| Dir[Rails.root.join(pattern)] }.uniq
    expect(files.size).to be > 50 # la liste des sources n'est jamais vide par erreur de motif
    offenders = files.flat_map do |path|
      File.readlines(path).each_with_index.filter_map { |line, i| "#{path.delete_prefix("#{Rails.root}/")}:#{i + 1}: #{line.strip}" if line.match?(/Terminal/) }
    end
    expect(offenders).to eq([])
  end
end
