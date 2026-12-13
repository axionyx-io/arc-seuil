# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-07, V2 point 15. Regeste de e8f3d51d par Axionyx (02/12 20h39), mineurs :
# « mailto: » écrit en entier jamais devenu lien (tapé ou collé) ; à 1440, un e-mail du bas de la liste laissait le titre
# hors écran ; Comparer collait ancien et nouveau texte et soulignait l'ajout (confondu avec un vrai soulignement).
# Le compte des listes a), i. est prouvé par Vitest (paste.spec.ts).
RSpec.describe "Éditeur et règlements : mineurs du regeste de e8f3d51d", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:policy) do
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: true).tap do |p|
        p.update_columns(body_format: "rt1", body_doc_i18n: { "fr" => { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Port du casque" } ] } ] } }) # rubocop:disable Rails/SkipsModelValidations -- version d'origine
      end
    end
  end

  before { map_groups!(acme) }

  def editor = find(".rt-editor .ProseMirror", match: :first)

  it "« mailto: » écrit en entier devient un lien, tapé comme collé ; une adresse nue non" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    editor.find("p", match: :first).click
    editor.send_keys(:end, " mailto:accueil@acme.example ")
    expect(editor).to have_css("a[href='mailto:accueil@acme.example']")
    page.execute_script(<<~JS, editor.native)
      const dt = new DataTransfer();
      dt.setData("text/plain", "Écrire à mailto:info@acme.example ou info@acme.example");
      arguments[0].dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }));
    JS
    expect(editor).to have_css("a[href='mailto:info@acme.example']", count: 1)
    expect(editor).to have_css("a", count: 2)
  end

  it "Comparer sépare l'ancien du nouveau et n'y souligne pas l'ajout" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    editor.find("p", match: :first).click
    editor.send_keys(:end, [ :shift, :home ], [ :control, "u" ])
    click_button "Enregistrer"
    expect(page).to have_css("[data-testid=policy-diff-format]", text: /normale → souligné/)
    styles = page.evaluate_script(<<~JS)
      (() => { const ins = document.querySelector(".policy-diff del + ins"); const s = getComputedStyle(ins);
               return { line: s.textDecorationLine, gap: ins.getBoundingClientRect().left - ins.previousElementSibling.getBoundingClientRect().right }; })()
    JS
    expect(styles["line"]).to eq("none")
    expect(styles["gap"]).to be >= 4
  end

  it "à 1440, choisir un e-mail du bas de la liste amène son titre à l'écran" do
    page.current_window.resize_to(1440, 900)
    sign_in_through_ui("b.keller")
    visit "/app#/admin/email_templates"
    last = all("nav.email-list button").last
    last.scroll_to(:bottom)
    name = last.text.lines.first.strip
    last.click
    expect(page).to have_css(".email-form-title", text: name)
    visible = page.evaluate_script(<<~JS)
      (() => { const r = document.querySelector(".email-form-title").getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; })()
    JS
    expect(visible).to be(true)
  end
end
