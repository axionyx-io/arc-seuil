# frozen_string_literal: true

require "rails_helper"

# Passe Safari (WebKit de Playwright) : message de refus d'un champ riche amené à l'écran (V2 point 15).
# Regeste de l'assemblage 01befd21, ROUGE en WebKit seul : après un import trop long,
# le curseur est en fin de texte ; quand l'éditeur reprenait le focus, WebKit calait la vue sur ce curseur (preventScroll
# ne tient pas pour la sélection d'un contenteditable) et le message, au-dessus de l'éditeur, partait hors écran
# (-2 258 px à 1280, -4 124 px à 390), après Enregistrer comme après le clic du bandeau. Correctif tranché par Axionyx
# (09h40) : focus sans défilement, curseur au DÉBUT, puis le message amené à l'écran une image plus tard.
# Exigences couvertes : ACC-01 (WCAG 3.3.1), V2 point 15.
RSpec.describe "Passe Safari (WebKit) : refus d'un champ riche plus haut que l'écran", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  # Sous le bandeau de démonstration ET la barre du haut, et le message au premier plan à son bord haut (démo e33b6b0e,
  # relecture2 15h03 : message sous la barre, bandeau de 32 px non compté).
  # Lot du 11/12, item 13 (limite bs-m3 levée) : la LÉGENDE de l'éditeur aussi.
  def visible_js(selector = "#welcome-error")
    "(() => { const m = document.querySelector(#{selector.to_json}); if (!m) return false; const r = m.getBoundingClientRect(); " \
      "const top = Math.max(0, ...['.seuil-demo-banner', '.topbar'].map((s) => document.querySelector(s)).filter(Boolean)" \
      ".map((e) => e.getBoundingClientRect().bottom)); const hit = document.elementFromPoint(r.left + r.width / 2, r.top + 1); " \
      "return r.top >= top && r.bottom <= innerHeight && !!hit && m.contains(hit); })()"
  end

  before { map_groups!(acme) }

  # Décalage du curseur dans l'éditeur focalisé (caractères depuis le début), -1 sans sélection dans l'éditeur.
  # Regeste 835d6e0e (relecture2 09h59) : le curseur annoncé au début était en FIN de texte (3194/3194).
  def caret_offset
    page.evaluate_script(<<~JS)
      (() => { const e = document.activeElement; const s = getSelection(); if (!s.rangeCount || !e.contains(s.anchorNode)) return -1;
        const g = document.createRange(); g.setStart(e, 0); g.setEnd(s.anchorNode, s.anchorOffset); return g.toString().length; })()
    JS
  end

  # Curseur au DÉBUT ; une frappe écrit au début du texte. R2 (lot reliquat 09/12, alignement sur Studio › Textes) :
  # elle corrige le champ, donc son message, sa marque et le bandeau du haut tombent aussitôt.
  def expect_typing_at_start_lifts_refusal
    expect(caret_offset).to eq(0)
    page.driver.with_playwright_page { |pw| pw.keyboard.type("Z") }
    expect(page.evaluate_script("document.activeElement.innerText.startsWith('Z')")).to be(true)
    expect(page).to have_no_css("#welcome-error")
    expect(page).to have_no_css("[data-testid='rich-welcome'] .ProseMirror[aria-invalid]")
    expect(page).to have_no_css("[data-testid='fields-to-fix']")
  end


  def message_in_view?(selector = "#welcome-error")
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
    loop do
      return true if page.evaluate_script(visible_js(selector))
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.1
    end
  end

  [ [ 1280, 800 ], [ 390, 844 ] ].product([ true, false ]).each do |(width, height), demo|
    it "#{width} px (bandeau démo : #{demo}) : message visible sous ce qui est collé en haut et focus dans l'éditeur, après Enregistrer et après le bandeau" do
      allow(Seuil::Demo).to receive(:enabled?).and_return(demo)
      page.current_window.resize_to(width, height)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/sites/#{site.public_id}"
      editor = find("[data-testid='rich-welcome'] .ProseMirror", wait: 15)
      # Comme après l'import : texte trop long, plus haut que l'écran, curseur en FIN de texte.
      page.execute_script(<<~JS, editor)
        const paragraphs = Array.from({ length: 60 }, (_, i) => ({ type: "paragraph", content: [{ type: "text", text: `Ligne ${i} `.padEnd(50, "x") }] }));
        arguments[0].editor.chain().setContent({ type: "doc", content: paragraphs }, { emitUpdate: true }).focus("end").run();
        arguments[0].blur(); // comme après la fenêtre d'import : sélection en fin de texte, focus hors de l'éditeur
        window.scrollTo(0, 0);
      JS
      expect(page.evaluate_script("arguments[0].getBoundingClientRect().height > innerHeight", editor)).to be(true)
      expect(page).to(demo ? have_css(".seuil-demo-banner") : have_no_css(".seuil-demo-banner"))
      click_button "Enregistrer"
      expect(page).to have_css("[data-testid='rich-welcome'] .ProseMirror:focus", wait: 10)
      expect(message_in_view?).to be(true), "message hors écran après Enregistrer (#{width} px)"
      expect(message_in_view?("[data-testid='rich-welcome'] > legend")).to be(true), "légende hors écran après Enregistrer (#{width} px)"
      expect(caret_offset).to eq(0)

      page.execute_script("window.scrollTo(0, document.body.scrollHeight); document.activeElement.blur()")
      find("[data-testid='fields-to-fix']").click
      expect(page).to have_css("[data-testid='rich-welcome'] .ProseMirror:focus", wait: 10)
      expect(message_in_view?).to be(true), "message hors écran après le clic du bandeau (#{width} px)"
      expect(message_in_view?("[data-testid='rich-welcome'] > legend")).to be(true), "légende hors écran après le clic du bandeau (#{width} px)"
      expect_typing_at_start_lifts_refusal
    end
  end
end
