# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (éditeur type Word, P4 minimum Word). Contrôle du code de a9999f5e par Axionyx
# (02/12 19h57) : BLOQUANT, un copier-coller À L'INTÉRIEUR de l'éditeur passait par le nettoyage Word (pastille de
# donnée devenue son libellé, couleur, image et saut de page perdus) ; MAJEUR 1, un presse-papiers Word avec image
# remplaçait le texte par l'image. La copie est celle que ProseMirror écrit lui-même (événement copy du navigateur).
RSpec.describe "Éditeur : copier-coller interne gardé, image de Word ignorée", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:png) { Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==") }
  let(:asset) do
    with_tenant(acme) do
      RichTextAsset.new(filename: "plan.png", content_type: "image/png", byte_size: png.bytesize, width: 1, height: 1,
                        sha256: Digest::SHA256.hexdigest(png)).tap do |a|
        a.image.attach(io: StringIO.new(png), filename: "image.png", content_type: "image/png")
        a.save!
      end
    end
  end
  let(:policy) do
    body = { "type" => "doc", "content" => [
      { "type" => "paragraph", "content" => [
        { "type" => "text", "text" => "Bienvenue chez " }, { "type" => "variable", "attrs" => { "key" => "tenant.name" } },
        { "type" => "text", "text" => " rouge", "marks" => [ { "type" => "textStyle", "attrs" => { "color" => "red-700" } } ] }
      ] },
      { "type" => "pageBreak" },
      { "type" => "image", "attrs" => { "asset" => asset.public_id, "sha256" => asset.sha256, "alt" => "Plan", "width" => 50, "align" => "left" } },
      { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Fin" } ] }
    ] }
    with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true).revise!(body_doc_i18n: { "fr" => body }) }
  end

  before { map_groups!(acme) }

  def editor = find(".rt-editor .ProseMirror", match: :first)

  def counts
    page.evaluate_script(<<~JS)
      (() => { const e = document.querySelector(".rt-editor .ProseMirror");
        return { chips: e.querySelectorAll("[data-variable], .rt-var-chip").length, breaks: e.querySelectorAll(".rt-page-break, [data-page-break]").length,
                 images: e.querySelectorAll("img").length, red: e.querySelectorAll("[class*='rt-c-red-700']").length, text: e.innerText }; })()
    JS
  end

  it "copier puis coller dans l'éditeur garde pastille, couleur, saut de page et image, sans note de nettoyage" do # rubocop:disable RSpec/ExampleLength -- copie puis collage réels, un seul geste
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    expect(editor).to have_css("img")
    before = counts
    expect(before.values_at("chips", "breaks", "images", "red")).to all(be >= 1)
    editor.click
    editor.send_keys([ :control, "a" ])
    page.execute_script(<<~JS, editor.native)
      const el = arguments[0];
      const dt = new DataTransfer();
      el.dispatchEvent(new ClipboardEvent("copy", { clipboardData: dt, bubbles: true, cancelable: true }));
      window.__copied = dt.getData("text/html");
      window.__plain = dt.getData("text/plain");
    JS
    expect(page.evaluate_script("window.__copied")).to include("data-pm-slice")
    editor.send_keys([ :control, :end ])
    # Attendre la sélection refermée DANS L'ÉTAT DE PROSEMIRROR (et non celle du DOM) : il ne la reprend du DOM qu'à
    # l'événement selectionchange, asynchrone ; sous charge (CI de eb7dba93, graine 45570), le DOM était déjà réduit,
    # l'état encore « tout sélectionné », et le collage remplaçait le document (comptes inchangés au lieu de doublés).
    Timeout.timeout(5) { sleep 0.05 until page.evaluate_script("arguments[0].editor.state.selection.empty", editor.native) }
    page.execute_script(<<~JS, editor.native)
      const el = arguments[0];
      const dt = new DataTransfer();
      dt.setData("text/html", window.__copied);
      dt.setData("text/plain", window.__plain);
      el.dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }));
    JS
    after = counts
    expect(after.values_at("chips", "breaks", "images", "red")).to eq(before.values_at("chips", "breaks", "images", "red").map { |n| n * 2 })
    expect(after["text"]).not_to include("{{")
    expect(page).to have_no_css("[data-testid=paste-note]")
  end

  it "un presse-papiers Word avec image garde le texte et dit l'image ignorée" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    editor.click
    editor.send_keys([ :control, :end ])
    page.execute_script(<<~JS, editor.native)
      const el = arguments[0];
      const dt = new DataTransfer();
      dt.setData("text/html", '<html xmlns:o="urn:schemas-microsoft-com:office:office"><body><p class=MsoNormal>Texte de Word gardé<img src="file:///C:/x/clip_image001.png"></p></body></html>');
      dt.setData("text/plain", "Texte de Word gardé");
      const bytes = Uint8Array.from(atob("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="), c => c.charCodeAt(0));
      dt.items.add(new File([bytes], "image.png", { type: "image/png" }));
      el.dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }));
    JS
    expect(editor).to have_text("Texte de Word gardé")
    expect(find("[data-testid=paste-note]")).to have_text("1 image non reprise")
    expect(counts["images"]).to eq(1) # l'image du document seulement, rien de téléversé
  end
end
