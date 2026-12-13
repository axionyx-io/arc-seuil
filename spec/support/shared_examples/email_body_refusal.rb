# frozen_string_literal: true

# E-mails : corps refusé par le serveur (trop long), dit ET marqué comme sur la fiche du site, en Chromium
# (spec/system/admin/email_body_refusal_spec.rb) et en WebKit (spec/system/webkit/email_body_refusal_spec.rb).
# Regeste ba07fed1 (relecture2 08/12 18:17Z, Axionyx 19h17) : message nommé lisible, mais éditeur ni marqué
# (aria-invalid, aria-describedby) ni focalisé ; le focus restait sur « Enregistrer ».
RSpec.shared_examples "corps d'e-mail refusé, marqué et amené" do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
  end

  def message_below_sticky?
    script = <<~JS
      (() => { const m = document.getElementById('email_body-error'); if (!m) return false; const r = m.getBoundingClientRect();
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
    it "#{width} px (bandeau démo : #{demo}) : corps trop long, message nommé au-dessus de l'éditeur, éditeur marqué, sous la barre, curseur au début" do
      allow(Seuil::Demo).to receive(:enabled?).and_return(demo)
      page.current_window.resize_to(width, height)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/email_templates"
      find("nav.email-list", wait: 15).click_button("Invitation au visiteur")
      editor = find(".ProseMirror", text: "Bonjour", wait: 10) # le corps (l'objet est aussi un éditeur)
      expect(page).to(demo ? have_css(".seuil-demo-banner") : have_no_css(".seuil-demo-banner"))
      # Texte ajouté à la fin, blocs obligatoires gardés : seul le dépassement est refusé ; curseur en fin de texte.
      page.execute_script(<<~JS, editor)
        const paragraphs = Array.from({ length: 420 }, (_, i) => ({ type: "paragraph", content: [{ type: "text", text: `Ligne ${i} `.padEnd(50, "x") }] }));
        const doc = arguments[0].editor.getJSON(); doc.content.push(...paragraphs);
        arguments[0].editor.chain().setContent(doc, { emitUpdate: true }).focus("end").run();
        arguments[0].blur();
      JS
      expect(page).to have_css(".ProseMirror", text: "Ligne 419")
      find("button", text: "Enregistrer", exact_text: true).scroll_to(:center)
      accept_confirm { click_button "Enregistrer" }
      message = find("#email_body-error", wait: 10)
      expect(message.text).to match(/\ACorps de l'e-mail \(FR\)\p{Zs}?:\p{Zs}texte trop long \(\d+\p{Zs}\d{3} caractères, 20\p{Zs}000 au plus\)\.\z/)
      expect(page).to have_css("[data-testid='rich-email_body'] .ProseMirror[aria-invalid='true'][aria-describedby~='email_body-error']")
      expect(page).to have_css("[data-testid='rich-email_body'] .ProseMirror:focus", wait: 10)
      expect(message_below_sticky?).to be(true), "message hors de vue ou sous la barre (#{width} px)"
      expect(caret_offset).to eq(0)
    end
    # rubocop:enable RSpec/ExampleLength, RSpec/MultipleExpectations
  end
end
