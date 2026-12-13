# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-07, KIO-05, V2 point 15. Contrôle à l'écran du 02/12, rejoué :
# B1 collage Word = vraies listes (événement coller du navigateur, fragment au format Word 365 de
# spec/fixtures/files/paste/word365_lists.html : PAS un vrai presse-papiers Word) ; M4 ce qui change est dit ;
# M1 comparaison de versions ; M2 version remplacée en lecture seule ; M3 confirmation avant et avis après.
RSpec.describe "Règlements : geste réel du 02/12", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:word) { Rails.root.join("spec/fixtures/files/paste/word365_lists.html").read }

  let!(:signed) do
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "Port du casque obligatoire." }).tap do |p|
        create(:signature, policy: p, visitor: create(:visitor))
      end
    end
  end

  before { map_groups!(acme) }

  def paste_html(editor, html)
    editor.click
    page.execute_script(<<~JS, editor.native, html)
      const [el, html] = arguments;
      const dt = new DataTransfer();
      dt.setData("text/html", html);
      dt.setData("text/plain", "Puce alpha");
      el.dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }));
    JS
  end

  it "B1/M4/M3/M1/M2 : coller depuis Word, confirmer, comparer, puis l'ancienne version se lit sans se modifier" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- geste réel entier, du collage à la version remplacée
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{signed.public_id}"
    expect(page).to have_css("[data-testid=policy-signed-banner]", text: "signée par 1 visiteur")
    editor = find(".rt-editor .ProseMirror", match: :first)
    editor.find("p", match: :first).click
    editor.send_keys(:end, :enter)
    paste_html(editor, word)

    # B1 : vraies listes imbriquées, sans caractère de puce.
    expect(editor).to have_css("ul > li > ul > li", text: "Sous-puce bêta")
    expect(editor).to have_css("ol > li > ol > li", text: "Sous-étape a")
    expect(editor).to have_css("ol > li", text: "Étape deux")
    expect(editor).to have_no_text("·")
    expect(editor).to have_css("[class*='rt-al-center']", text: "Consignes de sécurité")
    # M5 : « rapport.zip » reste du texte ; M4 : la note dit les listes, l'image et le lien refusés.
    expect(editor).to have_no_css("a", text: "rapport.zip")
    note = find("[data-testid=paste-note]")
    expect(note).to have_text("Collé depuis Word")
    expect(note).to have_text("6 paragraphes de liste devenus de vraies listes")
    expect(note).to have_text("1 image non reprise")
    expect(note).to have_text("1 lien refusé")

    # M3 : confirmation avant, avis après ; refuser d'abord ne crée rien.
    dismiss_confirm(/signée par 1 visiteur.*version n°2.*signer de nouveau/m) { click_button "Enregistrer" }
    expect(with_tenant(acme) { Policy.where(kind: "safety").count }).to eq(1)
    accept_confirm(/version n°2/) { click_button "Enregistrer" }
    expect(page).to have_css("[data-testid=policy-saved]", text: "Version n°2 créée et en vigueur")
    v2 = with_tenant(acme) { Policy.current_for("safety") }
    expect(v2.version).to eq(2)
    expect(with_tenant(acme) { v2.rich_document("fr").to_h.to_json }).to include("bulletList", "orderedList")

    # M1 : la v2 se compare d'elle-même à la v1.
    within("[data-testid=policy-compare]") do
      expect(page).to have_css("[data-op=eq]", text: "Port du casque obligatoire.")
      expect(page).to have_css("[data-op=add]", text: "• Puce alpha")
      expect(page).to have_css("[data-op=add]", text: "1. Étape une")
    end

    # M2 : la v1 est remplacée : bandeau, aucune saisie, lien vers la v2, et sa comparaison avec la v2.
    visit "/app#/admin/policies/#{signed.public_id}"
    expect(page).to have_css("[data-testid=policy-superseded]", text: "remplacée par la n°2")
    expect(page).to have_no_css(".rt-editor")
    expect(page).to have_no_button("Enregistrer")
    expect(page).to have_css("[data-testid=policy-diff] [data-op=add]", text: "Étape deux")
    expect_accessible("Règlement : version remplacée et comparaison")
    click_link "Ouvrir la version n°2 (à modifier)"
    expect(page).to have_css(".rt-editor")
  end

  it "mineurs : quatre pictogrammes d'alignement distincts ; FR vidé refusé en clair" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{signed.public_id}"
    icons = %w[left center right justify].map { |a| find("button.rt-align-#{a} svg", visible: :all)["innerHTML"] }
    expect(icons.uniq.size).to eq(4)
    editor = find(".rt-editor .ProseMirror", match: :first)
    editor.click
    editor.send_keys([ :control, "a" ], :backspace)
    accept_confirm { click_button "Enregistrer" }
    expect(page).to have_css("[role=alert]", text: "Le texte en FR (langue de référence) est vide")
    expect(page).to have_no_text("Body doc")
  end

  context "with a 390 px phone" do # au téléphone
    before { driven_by :mobile }

    it "mineur : le ruban tient sur une ligne et le menu Données reste dans l'écran" do
      sign_in_through_ui("b.keller")
      visit "/app#/admin/policies/#{signed.public_id}"
      ribbon = find(".rt-ribbon", match: :first)
      expect(page.evaluate_script("arguments[0].getBoundingClientRect().height", ribbon.native)).to be < 80
      within(ribbon) { find("button[aria-expanded]", text: "Données", match: :first).click }
      box = page.evaluate_script(<<~JS)
        (() => { const r = document.querySelector(".rt-popover").getBoundingClientRect();
                 return [r.left, r.right, window.innerWidth]; })()
      JS
      expect(box[0]).to be >= 0
      expect(box[1]).to be <= box[2]
    end
  end
end
