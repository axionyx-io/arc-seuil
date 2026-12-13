# frozen_string_literal: true

# Ce que l'écran amène ou fait coller en haut se pose SOUS ce qui y est collé (bandeau de démonstration + barre du haut),
# avec ET sans bandeau, en Chromium (spec/system/admin/below_sticky_top_spec.rb) et en WebKit (passe Safari,
# spec/system/webkit/below_sticky_top_spec.rb). Démo e33b6b0e : relecture2 08/12 15h03, 15h10 et 15h12 (captures
# demo_e33b/msg-* et ruban-*), Axionyx 15h04, 15h10 et 15h12.
# Mesure INDÉPENDANTE du code : bas du bandeau et de la barre lus dans la page (`under`), et l'élément au premier plan à
# son bord haut (elementFromPoint), sinon il est caché même si ses coordonnées semblent bonnes.
RSpec.shared_examples "posé sous ce qui est collé en haut" do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:policy) do
    with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, title_i18n: { "fr" => "Règlement" }, body_i18n: { "fr" => "Ancien texte." }) }
  end

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:visitor_type) unless VisitorType.exists?
    end
  end

  # Vrai si `selector` (premier élément visible) a son bord haut sous `under` (sélecteurs collés comptés), dans la fenêtre,
  # et au premier plan à ce bord ; attente bornée (3 s) pour les défilements différés d'une image.
  def below_sticky?(selector, under: [ ".seuil-demo-banner", ".topbar" ])
    script = <<~JS
      (() => { const el = Array.from(document.querySelectorAll(#{selector.to_json})).find((e) => e.getClientRects().length); if (!el) return false;
        const r = el.getBoundingClientRect();
        const top = Math.max(0, ...#{under.to_json}.map((s) => document.querySelector(s)).filter(Boolean).map((e) => e.getBoundingClientRect().bottom));
        const hit = document.elementFromPoint(r.left + Math.min(r.width / 2, 40), r.top + 2);
        return r.top >= top - 0.5 && r.top + 2 < innerHeight && !!hit && el.contains(hit); })()
    JS
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
    loop do
      return true if page.evaluate_script(script)
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.1
    end
  end

  def long_doc_js
    "({ type: 'doc', content: Array.from({ length: 80 }, (_, i) => ({ type: 'paragraph', content: [{ type: 'text', text: `Ligne ${i} `.padEnd(50, 'x') }] })) })"
  end

  def start(width, height, demo, login = "b.keller")
    allow(Seuil::Demo).to receive(:enabled?).and_return(demo)
    page.current_window.resize_to(width, height)
    sign_in_through_ui(login)
  end

  def expect_banner(demo)
    expect(page).to(demo ? have_css(".seuil-demo-banner") : have_no_css(".seuil-demo-banner"))
  end

  [ [ 1280, 800 ], [ 390, 844 ] ].product([ true, false ]).each do |(width, height), demo|
    context "with #{width} px, bandeau démo : #{demo}" do
      # Le plus grave (relecture2 15h12) : ruban collé à top:0, DERRIÈRE la barre, avec et sans bandeau.
      it "ruban d'un éditeur long : en défilant, il colle SOUS la barre et reste au premier plan" do
        start(width, height, demo)
        visit "/app#/admin/policies/#{policy.public_id}"
        editor = find(".rt-editor .ProseMirror", match: :first, wait: 15)
        expect_banner(demo)
        page.execute_script("arguments[0].editor.commands.setContent(#{long_doc_js})", editor)
        page.execute_script("const r = arguments[0].getBoundingClientRect(); window.scrollTo(0, scrollY + r.top + 600)", editor)
        expect(page.evaluate_script("arguments[0].getBoundingClientRect().top < 0", editor)).to be(true) # éditeur entamé
        expect(below_sticky?(".rt-editor .rt-ribbon")).to be(true), "ruban caché sous ce qui est collé en haut"
      end

      it "fenêtre « Importer un PDF » : titre sous le bandeau" do
        start(width, height, demo)
        visit "/app#/admin/policies/#{policy.public_id}"
        within_editor = find(".rt-editor", match: :first, wait: 15)
        expect_banner(demo)
        page.driver.with_playwright_page do |pw|
          chooser = pw.expect_file_chooser { within_editor.find("[data-testid=rt-import-pdf]").click }
          chooser.set_files(Rails.root.join("spec/fixtures/pdf_import/10_reglement_interieur.pdf").to_s)
        end
        dialog = find("[data-testid=pdf-import] [role=dialog][aria-modal=true]", wait: 20)
        title = %([id="#{dialog['aria-labelledby']}"])
        expect(find(title)).to have_text("Importer « 10_reglement_interieur.pdf »")
        # La fenêtre est AU-DESSUS de la barre (z-index) : seul le bandeau la recouvre.
        expect(below_sticky?(title, under: [ ".seuil-demo-banner" ])).to be(true)
      end

      # Revue Axionyx sp-M1 de 8f2b0a9d (retenue par Axionyx 15h29) : dans la fenêtre d'import, le volet résultat
      # défile LUI-MÊME ; son ruban colle au haut du VOLET (rien de collé au-dessus), jamais 61/93 px plus bas.
      it "fenêtre « Importer un PDF » : en défilant le volet résultat, son ruban colle au haut du volet" do # rubocop:disable RSpec/ExampleLength -- ruban collé puis contour de focus (bs-m4) dans le même volet
        start(width, height, demo)
        visit "/app#/admin/policies/#{policy.public_id}"
        within_editor = find(".rt-editor", match: :first, wait: 15)
        expect_banner(demo)
        page.driver.with_playwright_page do |pw|
          chooser = pw.expect_file_chooser { within_editor.find("[data-testid=rt-import-pdf]").click }
          chooser.set_files(Rails.root.join("spec/fixtures/pdf_import/10_reglement_interieur.pdf").to_s)
        end
        result = find(".pdf-import__result .ProseMirror", wait: 20)
        page.execute_script("arguments[0].editor.commands.setContent(#{long_doc_js}); arguments[0].closest('.pdf-import__result').scrollTop = 600", result)
        stuck = <<~JS
          (() => { const pane = document.querySelector('.pdf-import__result'); const ribbon = pane.querySelector('.rt-ribbon');
            const p = pane.getBoundingClientRect(); const r = ribbon.getBoundingClientRect();
            const hit = document.elementFromPoint(r.left + Math.min(r.width / 2, 40), p.top + 2);
            return pane.scrollTop > 0 && Math.abs(r.top - p.top) <= 1 && !!hit && ribbon.contains(hit); })()
        JS
        expect(page.evaluate_script(stuck)).to be(true), "ruban du volet résultat décollé du haut du volet"
        # bs-m4 (regeste 70ece389, Axionyx 16h13) : contour de focus d'un bouton du ruban ENTIER dans le volet (qui rogne).
        page.driver.with_playwright_page { |pw| pw.keyboard.press("Shift") } # modalité clavier : :focus-visible
        outline = <<~JS
          (() => { const pane = document.querySelector('.pdf-import__result'); const btn = pane.querySelector('.rt-ribbon button'); btn.focus();
            const cs = getComputedStyle(btn); const r = btn.getBoundingClientRect();
            const out = parseFloat(cs.outlineOffset) + parseFloat(cs.outlineWidth);
            return { visible: btn.matches(':focus-visible'), top: r.top - out - pane.getBoundingClientRect().top }; })()
        JS
        ring = page.evaluate_script(outline)
        expect(ring["visible"]).to be(true)
        expect(ring["top"]).to be >= 0, "contour de focus rogné de #{-ring['top']} px au bord haut du volet"
      end

      # Regeste 8f2b0a9d (relecture2 15h35, Axionyx 15h35) : bandeau « Quitter le plein écran » du jumeau rogné sous le
      # bandeau de démonstration.
      it "jumeau du Studio en plein écran : sa barre (« Quitter le plein écran ») est sous le bandeau" do
        start(width, height, demo)
        visit "/app#/admin/studio"
        find("iframe.tablet-twin__screen", wait: 15)
        expect_banner(demo)
        find("[data-testid='full-enter']").click
        find("[data-testid='full-bar']")
        expect(below_sticky?("[data-testid='full-bar']", under: [ ".seuil-demo-banner" ])).to be(true)
        expect(below_sticky?("[data-testid='full-exit']", under: [ ".seuil-demo-banner" ])).to be(true)
      end

      it "nouvelle visite envoyée vide : le champ « Nom » amené par la validation native est sous la barre" do
        start(width, height, demo, "d.favre")
        visit "/app#/visits/new"
        find("[data-testid='visitors'] input[aria-label='Nom']", wait: 15)
        expect_banner(demo)
        page.execute_script("window.scrollTo(0, document.body.scrollHeight)")
        click_button "Enregistrer la visite"
        expect(page.evaluate_script("document.activeElement.getAttribute('aria-label')")).to eq("Nom")
        expect(below_sticky?("[data-testid='visitors'] input[aria-label='Nom']")).to be(true)
        # Regeste 8f2b0a9d (relecture2 15h35, Axionyx 15h35) : le champ ET son libellé visible « Nom » (50 % Chromium,
        # 100 % WebKit sous la barre).
        expect(below_sticky?("label[for='visitor-0-last_name']")).to be(true), "libellé « Nom » sous ce qui est collé"
        # ic-m4 (revue Axionyx de c946ee14) : un SECOND envoi vide amène encore le libellé.
        page.execute_script("document.activeElement.blur(); window.scrollTo(0, document.body.scrollHeight)")
        click_button "Enregistrer la visite"
        expect(page.evaluate_script("document.activeElement.getAttribute('aria-label')")).to eq("Nom")
        expect(below_sticky?("label[for='visitor-0-last_name']")).to be(true), "libellé « Nom » caché au 2e envoi"
      end

      # ic-m1 (revue Axionyx de c946ee14) : si les images ne partent pas pendant un envoi (onglet masqué), l'envoi suivant
      # amène quand même le champ refusé avec son libellé (le drapeau « premier champ » ne reste pas levé).
      it "nouvelle visite : un envoi sans images (onglet masqué) ne bloque pas l'envoi suivant" do
        start(width, height, demo, "d.favre")
        visit "/app#/visits/new"
        find("[data-testid='visitors'] input[aria-label='Nom']", wait: 15)
        expect_banner(demo)
        page.execute_script("window.__raf = window.requestAnimationFrame; window.requestAnimationFrame = () => 0")
        click_button "Enregistrer la visite"
        page.execute_script("window.requestAnimationFrame = window.__raf; document.activeElement.blur(); window.scrollTo(0, document.body.scrollHeight)")
        click_button "Enregistrer la visite"
        expect(page.evaluate_script("document.activeElement.getAttribute('aria-label')")).to eq("Nom")
        expect(below_sticky?("label[for='visitor-0-last_name']")).to be(true), "libellé « Nom » caché : envoi suivant bloqué"
      end

      # ic-m3 (revue Axionyx de c946ee14) : à ≤ 600 px le ruban d'un éditeur de la PAGE défile en largeur (overflow-x) et
      # rogne ce qui dépasse : le contour de focus de ses boutons doit tenir dedans, en haut et en bas.
      it "ruban d'un éditeur de la page : contour de focus entier dans le ruban" do
        start(width, height, demo)
        visit "/app#/admin/policies/#{policy.public_id}"
        find(".rt-editor .rt-ribbon button", match: :first, wait: 15)
        expect_banner(demo)
        page.driver.with_playwright_page { |pw| pw.keyboard.press("Tab") } # modalité clavier : :focus-visible
        ring = page.evaluate_script(<<~JS)
          (() => { const ribbon = document.querySelector('.rt-editor .rt-ribbon'); const btn = ribbon.querySelector('button:not([disabled])'); btn.focus();
            const cs = getComputedStyle(btn); const r = btn.getBoundingClientRect(); const box = ribbon.getBoundingClientRect();
            const out = parseFloat(cs.outlineOffset) + parseFloat(cs.outlineWidth);
            return { visible: btn.matches(':focus-visible'), top: r.top - out - box.top, bottom: box.bottom - (r.bottom + out) }; })()
        JS
        expect(ring["visible"]).to be(true)
        expect([ ring["top"], ring["bottom"] ].min).to be >= 0, "contour rogné (haut #{ring['top']}, bas #{ring['bottom']})"
      end

      it "lien « Aller au contenu » : le contenu focalisé est posé sous la barre" do
        start(width, height, demo)
        visit "/app#/admin/sites/#{site.public_id}"
        find("[data-testid='rich-welcome'] .ProseMirror", wait: 15)
        expect_banner(demo)
        page.execute_script("window.scrollTo(0, 0); document.activeElement.blur()")
        page.driver.with_playwright_page { |pw| pw.keyboard.press("Tab") }
        expect(page.evaluate_script("document.activeElement.classList.contains('skip')")).to be(true)
        page.driver.with_playwright_page { |pw| pw.keyboard.press("Enter") }
        expect(page.evaluate_script("document.activeElement.id")).to eq("main")
        # La CIBLE focalisée (#main) se pose sous ce qui est collé : sans cela son bord haut, donc le focus, est caché
        # (WCAG 2.4.11) ; mesuré sans correctif : #main à y=0, barre jusqu'à 61 (93 avec le bandeau).
        expect(below_sticky?("#main")).to be(true)
      end

      it "aperçu d'un e-mail : panneau amené sous la barre" do
        start(width, height, demo)
        visit "/app#/admin/email_templates"
        find("nav.email-list", wait: 15).click_button("Invitation au visiteur")
        expect_banner(demo)
        click_button "Aperçu"
        find("[data-testid='email-preview']", wait: 10)
        expect(below_sticky?("[data-testid='email-preview']")).to be(true)
      end

      it "règlement sans titre : le refus est amené sous la barre" do
        start(width, height, demo)
        visit "/app#/admin/policies/new"
        select "Sécurité", from: "Type"
        expect_banner(demo)
        page.execute_script("window.scrollTo(0, 0)")
        click_button "Enregistrer"
        find("[data-testid='policy-error']", wait: 10)
        expect(below_sticky?("[data-testid='policy-error']")).to be(true)
      end
    end
  end
end
