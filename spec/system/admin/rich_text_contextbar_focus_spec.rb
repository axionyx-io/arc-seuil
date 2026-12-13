# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (éditeur riche, barre de l'image), ACC-01 (WCAG 2.1 AA, 2.4.3 ordre du focus). Défaut
# qualifié par Axionyx le 08/12 (banc de la modale d'import, 1 à 2 fois sur 20) et tranché par Axionyx à 08h15 : la
# barre de l'image (largeur, alignement, texte alternatif) se démontait pendant que le focus y était et le navigateur le
# rendait au <body>. Le focus revient désormais dans l'éditeur.
RSpec.describe "Éditeur : barre de l'image démontée avec le focus dedans", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:png) { Rails.root.join("spec/fixtures/files/theme/fond.png").to_s }

  before { map_groups!(acme) }

  def editor = find(".rt-editor .ProseMirror", match: :first)

  it "l'image désélectionnée pendant que l'alignement a le focus : le focus revient dans l'éditeur, jamais sur la page" do
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    editor.click
    editor.send_keys("Plan du site")
    page.driver.with_playwright_page do |pw|
      chooser = pw.expect_file_chooser { find(".rt-editor button[aria-label='Image']", match: :first).click }
      chooser.set_files(png)
    end
    editor.find("img").click
    bar = find(".rt-contextbar", wait: 10)
    bar.find("select", match: :first).click
    page.execute_script("arguments[0].focus()", bar.all("select").last)
    expect(page.evaluate_script("!!document.activeElement.closest('.rt-contextbar')")).to be(true)

    # Ce que faisait le Tab du banc : l'image cesse d'être sélectionnée, la barre se démonte, focus encore dedans.
    page.execute_script("document.querySelector('.rt-editor .ProseMirror').editor.commands.setTextSelection(1)")
    expect(page).to have_no_css(".rt-contextbar")
    # Tiptap rend le focus une image plus tard (commands.focus → requestAnimationFrame) : attente bornée, jamais une
    # lecture immédiate (la lecture immédiate rendait cette spec dépendante du minutage, 08/12 09h25).
    expect(page).to have_css(".rt-editor .ProseMirror:focus", wait: 5)
    expect(page.evaluate_script("document.activeElement === document.body")).to be(false)
  end
end
