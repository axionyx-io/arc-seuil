# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-13, V2 point 15, G10 (contrôle du 02/12 18h15). L'administrateur écrit dans le corps de
# l'invitation (gras, donnée en pastille par le menu « Données ») et le prévisualise : rendu du serveur, blocs obligatoires
# par leur VRAI rendu (QR en image, lieu), données d'exemple cohérentes ; puis enregistre.
RSpec.describe "Administration : textes des e-mails (ADM-13)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:visitor_type) }
    create(:site, name: "Hall commun", tenants: [ acme ])
  end

  it "écrit dans le corps avec une donnée en pastille, prévisualise le vrai rendu, puis enregistre" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- geste entier, de la saisie à l'enregistrement
    sign_in_through_ui("b.keller")
    click_link "E-mails"
    find("nav.email-list").click_button("Invitation au visiteur")
    body = find(".rt-editor .ProseMirror")
    body.find("p", match: :first).click
    body.send_keys(:end, :enter, [ :control, "b" ], "Bienvenue ", [ :control, "b" ])
    find(".rt-editor").click_button("Données")
    find(".rt-editor [role=menu]").click_button("Prénom du visiteur")
    expect(body).to have_css(".rt-var-chip", text: "Prénom du visiteur")

    click_button "Aperçu"
    preview = find("[data-testid='email-preview']")
    expect(preview).to have_css("strong", text: "Bienvenue")
    expect(preview).to have_text("Camille")
    expect(preview).to have_text("Hall commun")
    expect(preview).to have_css("img[src^='data:image/png;base64,']")
    expect(preview).to have_no_text("QR d'arrivée")

    accept_confirm { click_button "Enregistrer" }
    expect(page).to have_content("Enregistré : utilisé pour les prochains envois.")
    saved = with_tenant(acme) { EmailTemplate.sole }
    expect(saved.rich_document.plain_text).to match(/Bienvenue[[:space:]]\{\{visitor\.first_name\}\}/) # espace insécable possible (navigateur)
  end
end
