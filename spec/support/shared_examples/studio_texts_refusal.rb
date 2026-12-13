# frozen_string_literal: true

# Studio › Textes : un texte refusé par le serveur (422 nommé) est dit COMME sur la fiche du site, en Chromium
# (spec/system/admin/studio_texts_refusal_spec.rb) et en WebKit (spec/system/webkit/studio_texts_refusal_spec.rb).
# Démo 272f0f55 (relecture2 08/12 17h42, Axionyx 18h42) : accueil trop long → seulement « Les textes n'ont pas pu être
# enregistrés. Réessayez. », alors que le serveur nommait le champ, la langue et la limite ; champ non marqué, hors de vue.
# Mesure INDÉPENDANTE : bas du bandeau et de la barre lus dans la page, et le message au premier plan à son bord haut.
RSpec.shared_examples "refus nommé de l'onglet Textes du Studio" do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def message_below_sticky?
    script = <<~JS
      (() => { const m = document.getElementById('site_text_welcome-error'); if (!m) return false; const r = m.getBoundingClientRect();
        const top = Math.max(0, ...['.seuil-demo-banner', '.topbar'].map((s) => document.querySelector(s)).filter(Boolean).map((e) => e.getBoundingClientRect().bottom));
        const hit = document.elementFromPoint(r.left + Math.min(r.width / 2, 40), r.top + 2);
        return r.top >= top - 0.5 && r.top + 2 < innerHeight && !!hit && m.contains(hit); })()
    JS
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
    loop do
      return true if page.evaluate_script(script)
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.1
    end
  end

  def caret_offset
    page.evaluate_script(<<~JS)
      (() => { const e = document.activeElement; const s = getSelection(); if (!s.rangeCount || !e.contains(s.anchorNode)) return -1;
        const g = document.createRange(); g.setStart(e, 0); g.setEnd(s.anchorNode, s.anchorOffset); return g.toString().length; })()
    JS
  end

  [ [ 1280, 800 ], [ 390, 844 ] ].product([ true, false ]).each do |(width, height), demo|
    # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- un geste entier : saisie, refus, message, marque, vue, curseur
    it "#{width} px (bandeau démo : #{demo}) : accueil trop long, message du serveur au-dessus de l'éditeur, champ marqué, sous la barre, curseur au début" do
      allow(Seuil::Demo).to receive(:enabled?).and_return(demo)
      page.current_window.resize_to(width, height)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/studio"
      expect(page).to have_css(".studio-kiosks", wait: 15)
      within("nav.studio-tabs") { click_button "Textes" }
      editor = find("[data-testid='rich-site_text_welcome'] .ProseMirror", wait: 15)
      expect(page).to(demo ? have_css(".seuil-demo-banner") : have_no_css(".seuil-demo-banner"))
      # 2 600 caractères (limite 2 000), curseur en FIN, puis la page défilée vers le bouton du bas.
      page.execute_script(<<~JS, editor)
        const paragraphs = Array.from({ length: 52 }, (_, i) => ({ type: "paragraph", content: [{ type: "text", text: `Ligne ${i} `.padEnd(50, "x") }] }));
        arguments[0].editor.chain().setContent({ type: "doc", content: paragraphs }, { emitUpdate: true }).focus("end").run();
        arguments[0].blur();
      JS
      find("[data-testid='texts-save']").scroll_to(:center)
      find("[data-testid='texts-save']").click
      message = find("#site_text_welcome-error", wait: 10)
      expect(message.text).to match(/\AAccueil.*\(FR\)\p{Zs}?:\p{Zs}texte trop long \(2\p{Zs}600 caractères, 2\p{Zs}000 au plus\)\.\z/)
      expect(page).to have_no_text("Les textes n'ont pas pu être enregistrés")
      # Au-dessus de l'éditeur concerné, et l'éditeur marqué (aria-invalid, décrit par le message).
      expect(page.evaluate_script("document.getElementById('site_text_welcome-error').compareDocumentPosition(arguments[0]) & Node.DOCUMENT_POSITION_FOLLOWING", editor)).to be > 0
      expect(page).to have_css("[data-testid='rich-site_text_welcome'] .ProseMirror[aria-invalid='true'][aria-describedby~='site_text_welcome-error']")
      expect(page).to have_css("[data-testid='rich-site_text_welcome'] .ProseMirror:focus", wait: 10)
      expect(message_below_sticky?).to be(true), "message hors de vue ou sous la barre (#{width} px)"
      expect(caret_offset).to eq(0)
      # Revue ap-m5 (revue de code ba07fed1) : corrigé, le message tombe dès la saisie, pas au prochain enregistrement.
      find("[data-testid='rich-site_text_welcome'] .ProseMirror:focus").send_keys(:delete)
      expect(page).to have_no_css("#site_text_welcome-error")
      expect(page).to have_no_css("[data-testid='rich-site_text_welcome'] .ProseMirror[aria-invalid]")
    end
    # rubocop:enable RSpec/ExampleLength, RSpec/MultipleExpectations
  end
end
