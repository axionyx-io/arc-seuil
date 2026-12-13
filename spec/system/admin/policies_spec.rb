# frozen_string_literal: true

require "rails_helper"

# Plan du lot 1 §4.5 : un règlement piégé, rendu dans le navigateur, ne déclenche ni alerte ni violation CSP. V2 point 15 :
# le texte se rédige dans l'éditeur riche ; le piège est TAPÉ (reste du texte) et COLLÉ en HTML (nettoyé au collage, puis
# refusé par le schéma fermé côté serveur).
RSpec.describe "Back-office : rédaction d'un règlement (ADM-07)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:typed) { %(<img src=x onerror="alert('xss')">) }
  let(:pasted) { %(<p>Port du <b>badge</b></p><img src=x onerror="alert('xss')"><p><a href="javascript:alert(1)">clic</a></p><script>alert(2)</script>) }

  def editor = find(".rt-editor .ProseMirror", match: :first)

  before { map_groups!(acme) }

  it "crée un règlement, montre l'aperçu assaini puis la version 2 après changement du texte" do # rubocop:disable RSpec/ExampleLength -- piège tapé ET collé, puis version 2
    dialogs = []
    violations = []
    page.driver.with_playwright_page do |playwright|
      playwright.on("dialog", ->(dialog) { dialogs << dialog.message && dialog.dismiss })
      playwright.on("console", ->(message) { violations << message.text if message.text.include?("Content Security Policy") })
    end
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    select "Sécurité", from: "Type"
    fill_in "Titre (FR)", with: "Sécurité du site"
    editor.click
    page.execute_script(<<~JS, editor.native, pasted)
      const [el, html] = arguments;
      const dt = new DataTransfer();
      dt.setData("text/html", html);
      el.dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }));
    JS
    editor.send_keys(:enter, typed)
    click_button "Enregistrer"

    within("[data-testid='policy-preview']") do
      expect(page).to have_css("strong", text: "badge")
      expect(page).to have_content(%(<img src=x onerror="alert('xss')">))
      expect(page).to have_no_css("img").and have_no_css("script").and have_no_link("clic")
    end
    editor.send_keys(:enter, "Casque obligatoire")
    click_button "Enregistrer"
    expect(page).to have_css("h1 .tag", text: "v2")
    expect([ dialogs, violations ]).to eq([ [], [] ])
  end
end
