# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (« comme Word » : coller depuis Word ou une page web garde gras, italique, couleur,
# listes et tableaux), CDC de la V2 §15 P7 (assaini, CSP intacte). Défaut trouvé le 08/12 par l'import PDF (point 16) et
# attribué par Axionyx (03h38) : le HTML collé était LU par le navigateur avec ses attributs style, et chaque lecture
# (template, div, DOMParser, même détachés) déclenchait « Applying inline style violates … style-src 'self' » (bloqué,
# signalé). Désormais les styles sont neutralisés EN TEXTE avant toute lecture, puis traduits en classes du schéma.
RSpec.describe "Éditeur : collage Word et page web sans violation de la CSP", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:policy) do
    with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, title_i18n: { "fr" => "R" }, body_i18n: { "fr" => "Texte." }) }
  end

  before { map_groups!(acme) }

  def paste_html(editor, html)
    editor.find("p", match: :first).click
    editor.send_keys(:end, :enter)
    page.execute_script(<<~JS, editor.native, html)
      const [el, html] = arguments;
      const dt = new DataTransfer();
      dt.setData("text/html", html);
      dt.setData("text/plain", "texte");
      el.dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }));
    JS
  end

  { "Word 365" => "word365_lists.html", "page web" => "web_page_styled.html" }.each do |source, file|
    it "collage depuis #{source} : mise en forme gardée en classes, aucune violation CSP" do # rubocop:disable RSpec/MultipleExpectations -- un collage, son effet et la console
      sign_in_through_ui("b.keller")
      visit "/app#/admin/policies/#{policy.public_id}"
      editor = find(".rt-editor .ProseMirror", match: :first)
      console = []
      page.driver.with_playwright_page { |pw| pw.on("console", ->(m) { console << m.text if m.type == "error" }) }
      paste_html(editor, Rails.root.join("spec/fixtures/files/paste", file).read)
      expect(page).to have_css("[data-testid=paste-note]")
      if file.start_with?("word")
        expect(editor).to have_css("ul > li > ul > li", text: "Sous-puce bêta")
        expect(editor).to have_css("[class*='rt-al-center']", text: "Consignes de sécurité")
      else
        expect(editor).to have_css("h2", text: "Horaires du site")
        expect(editor).to have_css("p.rt-al-center strong", text: "du lundi au vendredi")
        expect(editor).to have_css("em span[class*='rt-c-red'], span[class*='rt-c-red'] em", text: "sauf jours fériés") # italique ET rouge, dans l'ordre de ProseMirror
        expect(editor).to have_css("ul > li span[class*='rt-c-green']", text: "Accueil dès 7 h 30")
        expect(editor).to have_css("table td", text: "Lundi")
        expect(editor).to have_text('Le mot style="x" écrit dans le texte reste du texte.')
      end
      # Seuls table et col portent un style : la largeur minimale que la vue de tableau de prosemirror-tables pose par
      # CSSOM (permis par la CSP, aucune violation) ; rien du HTML collé.
      expect(editor).to have_no_css("[style]:not(table):not(col)")
      sleep 0.5 # les violations arrivent dans la console de façon asynchrone
      expect(console.grep(/Content Security Policy|inline style/)).to eq([])
    end
  end
end
