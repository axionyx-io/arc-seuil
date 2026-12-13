# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ACC-01 (WCAG 3.3.1), V2 point 15 (corps riche des e-mails). Démo 272f0f55 (relecture2 08/12 17h53,
# Axionyx 18h53) : un corps d'e-mail trop long était refusé par « Le texte est trop long. », sans champ, langue, nombre
# de caractères ni limite ; les autres écrans disent « Champ (FR) : texte trop long (N caractères, limite au plus). ».
RSpec.describe "E-mails : corps trop long dit avec le champ, la langue et la limite", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
  end

  it "Enregistrer un corps de plus de 20 000 caractères : « Corps de l'e-mail (FR) : texte trop long (N caractères, 20 000 au plus). »" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/email_templates"
    find("nav.email-list", wait: 15).click_button("Invitation au visiteur")
    editor = find(".ProseMirror", text: "Bonjour", wait: 10) # le corps (l'objet est aussi un éditeur)
    # Texte ajouté à la fin, blocs obligatoires gardés : seul le dépassement est refusé.
    page.execute_script(<<~JS, editor)
      const paragraphs = Array.from({ length: 420 }, (_, i) => ({ type: "paragraph", content: [{ type: "text", text: `Ligne ${i} `.padEnd(50, "x") }] }));
      const doc = arguments[0].editor.getJSON(); doc.content.push(...paragraphs);
      arguments[0].editor.chain().setContent(doc, { emitUpdate: true }).run();
    JS
    expect(page).to have_css(".ProseMirror", text: "Ligne 419")
    accept_confirm { click_button "Enregistrer" }
    alert = find("p.flash--alert[role='alert']", wait: 10)
    expect(alert.text).to match(/\ACorps de l'e-mail \(FR\)\p{Zs}?:\p{Zs}texte trop long \(\d+\p{Zs}\d{3} caractères, 20\p{Zs}000 au plus\)\.\z/)
  end
end
