# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : ADM-01, ADM-10 (ordre d'Axionyx du 28/11, lot C). Au Journal, la mise en
# service de la démonstration montrait « Entité modifiée · Nom : Démo SA → <nom présenté> » : le nom technique de l'entité
# fictive se lisait devant le client. Les entités et les sites fictifs naissent sous des noms NEUTRES qui ont du sens dans
# un journal de mise en service (« Votre entreprise », « Entité partenaire », « Siège », « Atelier », « Hall partagé ») :
# après installation et renommage par l'écran « Entité », le Journal lit « Votre entreprise → <nom présenté> », et aucun
# écran ne montre « Démo SA ».
RSpec.describe "Démonstration : noms neutres de l'installation", :roles, type: :system do
  let(:directory) do
    data = YAML.safe_load_file(Seuil::Seeds::Showcase::DIRECTORY)
    data["users"].each { |u| u["password"] = "mot-de-passe-de-demo" }
    Tempfile.new([ "annuaire-demo", ".yml" ]).tap { |f| f.write(data.to_yaml) && f.flush }
  end

  before do
    allow(Seuil::Adapters::Directory::Fake).to receive(:new).and_wrap_original { |m, **kw| m.call(**kw, path: directory.path) }
    allow($stdout).to receive(:puts) # résumé « Démo : … » du jeu
    Seuil::Seeds::Showcase.new.run(install: true)
  end

  after { directory.close! }

  it "ne montre jamais « Démo SA » : le Journal lit « Votre entreprise → nom présenté »", :aggregate_failures do
    expect(Tenant.order(:slug).pluck(:name)).to eq([ "Votre entreprise", "Entité partenaire" ])
    expect(Site.order(:name).pluck(:name)).to eq([ "Atelier", "Hall partagé", "Siège" ])

    visit "/app"
    fill_in "Identifiant", with: "demo.admin"
    fill_in "Mot de passe", with: "mot-de-passe-de-demo"
    click_button "Continuer"
    click_button "Votre entreprise" if page.has_button?("Votre entreprise", wait: 2)
    expect(page).to have_css(".brand-name", text: "Votre entreprise")
    expect(page).to have_no_text(/Démo (Partenaire )?SA/)

    visit "/app#/admin/tenant"
    fill_in "tenant-name", with: "Exemple Présenté SA"
    click_button "Enregistrer"
    expect(page).to have_css(".brand-name", text: "Exemple Présenté SA")

    visit "/app#/audit"
    expect(page).to have_css("[data-testid='audit-rows']", text: "Votre entreprise → Exemple Présenté SA")
    expect(page).to have_no_text(/Démo (Partenaire )?SA/)

    %w[/ /admin/sites /visits /parcels /admin/roles].each do |route|
      visit "/app##{route}"
      expect(page).to have_css("main h1")
      expect(page).to have_no_text(/Démo (Partenaire )?SA/)
    end
  end
end
