# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §11.1 « guide de migration depuis une solution SaaS (import des contacts et des
# règlements) », Q-L3-17 ; parcours de docs/migration-saas.md rejoué dans le navigateur, avec les fichiers d'exemple de
# spec/fixtures/files/migration.
RSpec.describe "Migration depuis une solution SaaS : carnet et règlements", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:files) { Rails.root.join("spec/fixtures/files/migration") }

  before { map_groups!(acme) }

  it "importe le carnet partagé après un aperçu, sans doublon ni ligne invalide" do
    sign_in_through_ui("b.keller")
    click_link "Carnet d'adresses"
    within("[data-testid='book-import']") do
      select "Carnet partagé de l'entité", from: "Carnet"
      attach_file "Fichier à importer", files.join("carnet.csv")
      expect(page).to have_content("Aperçu — à ajouter : 2 · déjà présentes : 1 · lignes refusées : 1.")
      expect(page).to have_content("Ligne 5")
      expect(with_tenant(acme) { Visitor.count }).to eq(0)
      click_button "Ajouter au carnet (2)"
      expect(page).to have_content("Import terminé — ajoutées : 2")
    end
    within("[data-testid='visitors']") { expect(page).to have_content("Marie Curie").and have_content("Lise Meitner") }
  end

  it "reprend un règlement en allemand depuis un fichier Markdown, titre compris, assaini à l'aperçu" do
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    fill_in "Titre (FR)", with: "Consignes de sécurité"
    # Corps dans l'éditeur riche (V2 point 15) : tapé au clavier en FR.
    find("[data-testid=rich-policy_body] .ProseMirror").click
    find("[data-testid=rich-policy_body] .ProseMirror").send_keys("Suivez les issues de secours.")
    select "DE", from: "Langue du fichier"
    attach_file "Fichier Markdown (.md)", files.join("reglement_de.md")
    expect(page).to have_content("« reglement_de.md » chargé")
    expect(find_field("Titre (DE)").value).to eq("Sicherheitshinweise")
    # Le Markdown est converti en contenu riche dans l'onglet DE : titre de section et gras, jamais la syntaxe ; la balise
    # <script> du fichier n'est jamais un élément.
    find("#policy_body-tab-de").click
    within("[data-testid=rich-policy_body] .ProseMirror") do
      expect(page).to have_css("h2, h3", text: "Bei Alarm")
      expect(page).to have_css("strong", text: "Notausgängen")
      # La balise du fichier reste du texte lisible, inerte : jamais un élément.
      expect(page).to have_no_text("##").and have_no_css("script").and have_text("<script>alert(1)</script>")
    end
    find("#policy_body-tab-fr").click
    expect(page).to have_css("[data-testid=rich-policy_body] .ProseMirror", text: "Suivez les issues de secours.")
    click_button "Enregistrer"
    within("[data-testid='policy-preview'] nav") { click_button "DE" }
    within("[data-testid='policy-preview']") do
      expect(page).to have_css("strong", text: "Notausgängen")
      expect(page).to have_no_css("script")
    end
  end
end
