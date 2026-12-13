# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (P4 minimum Word : insérer une image), contrôle du code de 629acff8 (l6, Axionyx et
# Axionyx 03h35). Un FICHIER glissé depuis le bureau sur l'éditeur n'était géré par rien : le navigateur pouvait
# l'ouvrir et quitter la page, texte non enregistré perdu. Une image déposée entre dans le texte (même chemin que le
# collage), tout autre fichier est refusé avec un message sans quitter la page, et l'écran prévient avant de décharger
# une saisie non enregistrée. Le dépôt est simulé par un DataTransfer réel (Playwright ne tire pas un fichier du bureau).
RSpec.describe "Éditeur : fichier déposé depuis le bureau", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:png) { Base64.strict_encode64(Rails.root.join("spec/fixtures/files/theme/fond.png").binread) }

  before { map_groups!(acme) }

  def editor = find(".rt-editor .ProseMirror", match: :first)

  def drop(name, type, base64)
    page.execute_script(<<~JS, editor.native, name, type, base64)
      const [el, name, type, data] = arguments;
      const bytes = Uint8Array.from(atob(data), (c) => c.charCodeAt(0));
      const dt = new DataTransfer();
      dt.items.add(new File([bytes], name, { type }));
      const box = el.getBoundingClientRect();
      const at = { clientX: box.left + box.width / 2, clientY: box.bottom - 4, dataTransfer: dt, bubbles: true, cancelable: true };
      el.dispatchEvent(new DragEvent("dragenter", at));
      el.dispatchEvent(new DragEvent("dragover", at));
      el.dispatchEvent(new DragEvent("drop", at));
    JS
  end

  def unload_prevented?
    page.evaluate_script(<<~JS)
      (() => { const e = new Event("beforeunload", { cancelable: true }); window.dispatchEvent(e); return e.defaultPrevented; })()
    JS
  end

  it "insère l'image déposée, refuse un autre fichier avec un message, garde la page et prévient avant de la quitter" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- un seul geste de dépôt, de bout en bout
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    expect(unload_prevented?).to be(false) # rien de saisi : on part sans question
    editor.click
    editor.send_keys("Texte à garder")
    address = page.current_url
    expect(unload_prevented?).to be(true)

    drop("plan.png", "image/png", png)
    expect(editor).to have_css("img", count: 1)
    expect(page).to have_no_css(".rt-editor [role=alert]")

    drop("notes.pdf", "application/pdf", Base64.strict_encode64("%PDF-1.4\n"))
    expect(page).to have_css(".rt-editor [role=alert]", text: "Fichier refusé : seules les images (PNG, JPEG) se déposent dans le texte.")
    expect(editor).to have_css("img", count: 1)
    expect(editor).to have_text("Texte à garder")
    expect(page.current_url).to eq(address)
  end

  # l8 : un fichier lâché HORS du texte, ailleurs sur la page de l'éditeur, ne fait jamais naviguer le
  # navigateur (dépôt annulé), alors que le texte et un vrai champ fichier gardent leur dépôt.
  it "annule le dépôt d'un fichier hors du texte, sans toucher au dépôt dans le texte ni sur un champ fichier" do
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    expect(editor).to be_visible
    cancelled = page.evaluate_script(<<~JS)
      (() => {
        const fire = (el, type) => {
          const dt = new DataTransfer();
          dt.items.add(new File(["x"], "plan.png", { type: "image/png" }));
          const e = new DragEvent(type, { dataTransfer: dt, bubbles: true, cancelable: true });
          el.dispatchEvent(e);
          return e.defaultPrevented;
        };
        const title = document.querySelector("h1, h2");
        const file = document.querySelector("input[type=file]");
        return { title_dragover: fire(title, "dragover"), title_drop: fire(title, "drop"), file_drop: fire(file, "drop") };
      })()
    JS
    expect(cancelled).to eq("title_dragover" => true, "title_drop" => true, "file_drop" => false)
  end

  # Même refus au DÉPÔT (geste de c6843e1f, MAJEUR) : 6, 13 et 28 Mio, « trop lourde », aucune requête, rien d'inséré.
  it "refuse au dépôt les photos de 6, 13 et 28 Mio en les disant trop lourdes, sans rien envoyer" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- trois tailles dans un seul écran
    posts = []
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    page.driver.with_playwright_page { |pw| pw.on("request", ->(r) { posts << r.url if r.method == "POST" && r.url.include?("rich_text/assets") }) }
    editor.click
    editor.send_keys("Texte à garder")
    [ 6, 13, 28 ].each do |mib|
      page.execute_script(<<~JS, editor.native, mib * 1024 * 1024)
        const [el, size] = arguments;
        const dt = new DataTransfer();
        dt.items.add(new File([new Uint8Array(size)], "photo.png", { type: "image/png" }));
        const box = el.getBoundingClientRect();
        const at = { clientX: box.left + box.width / 2, clientY: box.bottom - 4, dataTransfer: dt, bubbles: true, cancelable: true };
        el.dispatchEvent(new DragEvent("dragover", at));
        el.dispatchEvent(new DragEvent("drop", at));
      JS
      expect(page).to have_css(".rt-editor [role=alert]", exact_text: "Image trop lourde (5 Mo au plus).")
    end
    expect(editor).to have_no_css("img")
    expect(editor).to have_text("Texte à garder")
    expect(posts).to eq([])
  end
end
