# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (éditeur riche des textes du site ; lot du 11/12 item 13, légende à l'écran), ACC-01 (WCAG 3.3.1 identification des erreurs).
# Geste du 08/12 08h40 (Axionyx, import PDF dans l'accueil) tranché par Axionyx à 08h43 : un texte trop long
# était refusé par « Le texte est trop long. », sans dire lequel des huit champs riches de la fiche ni la limite. Le refus
# nomme désormais le champ, la langue et la limite, À CÔTÉ du champ concerné ; rien n'est écrit.
RSpec.describe "Fiche du site : texte riche trop long, erreur à côté du champ", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  # Décalage du curseur dans l'éditeur focalisé (caractères depuis le début), -1 sans sélection dans l'éditeur.
  # Regeste 835d6e0e (relecture2 09h59) : le curseur annoncé au début était en FIN de texte (3194/3194).
  def caret_offset
    page.evaluate_script(<<~JS)
      (() => { const e = document.activeElement; const s = getSelection(); if (!s.rangeCount || !e.contains(s.anchorNode)) return -1;
        const g = document.createRange(); g.setStart(e, 0); g.setEnd(s.anchorNode, s.anchorOffset); return g.toString().length; })()
    JS
  end

  # Curseur au DÉBUT ; une frappe écrit au début du texte.
  # R2 (lot reliquat 09/12, alignement sur Studio › Textes, revue ap-m5) : cette frappe corrige le champ, donc son
  # message, sa marque (aria-invalid) et le bandeau du haut tombent aussitôt, sans attendre le prochain enregistrement.
  def expect_typing_at_start_lifts_refusal(field)
    expect(caret_offset).to eq(0)
    page.driver.with_playwright_page { |pw| pw.keyboard.type("Z") }
    expect(page.evaluate_script("document.activeElement.innerText.startsWith('Z')")).to be(true)
    expect(page).to have_no_css("##{field}-error")
    expect(page).to have_no_css("[data-testid='rich-#{field}'] .ProseMirror[aria-invalid]")
    expect(page).to have_no_css("[data-testid='fields-to-fix']")
  end

  # La page défile deux images APRÈS le focus (regeste WebKit 01befd21) : position lue avec une attente bornée (3 s) ; un
  # message resté hors de vue reste faux jusqu'au bout.
  # Visible = sous le bandeau ET la barre, entier dans la fenêtre, et au premier plan à son bord haut.
  def visible_js(selector)
    "(() => { const m = document.querySelector(#{selector.to_json}); if (!m) return false; const r = m.getBoundingClientRect(); " \
      "const top = Math.max(0, ...['.seuil-demo-banner', '.topbar'].map((s) => document.querySelector(s)).filter(Boolean)" \
      ".map((e) => e.getBoundingClientRect().bottom)); const hit = document.elementFromPoint(r.left + r.width / 2, r.top + 1); " \
      "return r.top >= top && r.bottom <= innerHeight && !!hit && m.contains(hit); })()"
  end

  # Limite bs-m3 levée (lot du 11/12, item 13) : la LÉGENDE de l'éditeur (nom du champ) est à l'écran avec le message.
  def message_and_legend_in_view
    [ eventually?(visible_js("#welcome-error")), eventually?(visible_js("[data-testid='rich-welcome'] > legend")) ]
  end

  def eventually?(script)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
    loop do
      return true if page.evaluate_script(script)
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.1
    end
  end

  it "dit « Texte d'accueil (FR) : texte trop long (2 100 caractères, 2 000 au plus) » sous l'accueil, pas ailleurs" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{site.public_id}"
    editor = find("[data-testid='rich-welcome'] .ProseMirror", wait: 15)
    editor.click
    page.execute_script("arguments[0].editor.commands.setContent({ type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text: 'a'.repeat(2100) }] }] }, { emitUpdate: true })", editor)
    click_button "Enregistrer"
    message = "Texte d'accueil (FR) : texte trop long (2 100 caractères, 2 000 au plus)."
    within("[data-testid='rich-welcome']") do
      alert = find("[role='alert']", wait: 10)
      expect(alert.text.tr("  ", "  ")).to eq(message)
    end
    expect(find("[data-testid='rich-farewell']")).to have_no_css("[role='alert']")
    # Revue de code nm-m1 : une seule alerte annoncée (sous le champ) ; le bandeau du haut pointe le champ, sans role=alert.
    expect(page).to have_css("[role='alert']", count: 1)
    expect(find("[data-testid='fields-to-fix']").text).to eq("Un champ est à corriger : Texte d'accueil (FR).")
    expect(site.site_tenant_for(acme).reload.site_settings.to_h["texts_doc"].to_h).not_to have_key("welcome")
  end

  # Réserve (a) du geste du 08/12 08h53, tranchée par Axionyx à 08h54 : refus d'un champ BAS de page (consignes, en DE)
  # → onglet DE ouvert, champ à l'écran et focalisé ; une seule alerte ; le bandeau mène au champ.
  it "refus d'un champ bas de page : champ amené à l'écran, sur la bonne langue, avec le focus ; le bandeau y ramène" do
    page.current_window.resize_to(1280, 800)
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{site.public_id}"
    find("#instructions-tab-de", wait: 15).click
    editor = find("[data-testid='rich-instructions'] .ProseMirror")
    page.execute_script("arguments[0].editor.commands.setContent({ type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text: 'b'.repeat(2001) }] }] }, { emitUpdate: true })", editor)
    find("#instructions-tab-fr").click # l'utilisateur est reparti sur le FR et en haut de page avant d'enregistrer
    page.execute_script("window.scrollTo(0, 0)")
    click_button "Enregistrer"
    expect(page).to have_css("[data-testid='rich-instructions'] [role='alert']", wait: 10)
    expect(page).to have_css("[data-testid='rich-instructions'] .ProseMirror:focus", wait: 5)
    in_view = "(() => { const r = document.querySelector(\"[data-testid='rich-instructions'] .ProseMirror\").getBoundingClientRect(); return r.top >= 0 && r.top < innerHeight; })()"
    focused = "!!document.activeElement.closest(\"[data-testid='rich-instructions']\")"
    expect([ eventually?(in_view), page.evaluate_script(focused),
             find("#instructions-tab-de")["aria-selected"] ]).to eq([ true, true, "true" ])
    expect(page).to have_css("[role='alert']", count: 1)

    page.execute_script("window.scrollTo(0, 0); document.activeElement.blur()")
    find("[data-testid='fields-to-fix']").click
    expect(page).to have_css("[data-testid='rich-instructions'] .ProseMirror:focus", wait: 5) # après une image
    expect(eventually?(in_view)).to be(true)
  end

  # Réserve du geste combiné du 08/12 09h11 (relecture2, tranchée par Axionyx) : un champ plus haut que l'écran (import
  # PDF trop long) était centré et le message, dessous, restait hors de vue. Le message est au-dessus de l'éditeur et
  # c'est lui qui vient à l'écran, sous la barre collante du haut, après Enregistrer comme après le clic du bandeau ; le
  # focus est dans l'éditeur.
  # sm-m1 : bureau ET téléphone (390 px, barre du haut sur deux lignes possible).
  # Démo e33b6b0e (relecture2 15h03, Axionyx 15h04) : AVEC le bandeau « DÉMONSTRATION » (32 px, collé au-dessus de la
  # barre), le message était posé sous la barre (y=77-101, barre jusqu'à 93) ; visible = sous le bandeau ET la barre, et
  # c'est bien le message qui est au premier plan à son bord haut.
  [ [ 1280, 800 ], [ 390, 844 ] ].product([ true, false ]).each do |(width, height), demo|
  it "champ plus haut que l'écran (#{width} px, bandeau démo : #{demo}) : le message de refus est visible dans la fenêtre, focus dans l'éditeur" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(demo)
    page.current_window.resize_to(width, height)
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{site.public_id}"
    editor = find("[data-testid='rich-welcome'] .ProseMirror", wait: 15)
    page.execute_script(<<~JS, editor)
      const paragraphs = Array.from({ length: 60 }, (_, i) => ({ type: "paragraph", content: [{ type: "text", text: `Ligne ${i} `.padEnd(50, "x") }] }));
      arguments[0].editor.chain().setContent({ type: "doc", content: paragraphs }, { emitUpdate: true }).focus("end").run(); // curseur en fin, comme après l'import
    JS
    expect(page.evaluate_script("arguments[0].getBoundingClientRect().height > innerHeight", editor)).to be(true)
    expect(page).to(demo ? have_css(".seuil-demo-banner") : have_no_css(".seuil-demo-banner"))
    click_button "Enregistrer"
    expect(page).to have_css("[data-testid='rich-welcome'] .ProseMirror:focus", wait: 5)
    expect(message_and_legend_in_view).to eq([ true, true ])
    expect(caret_offset).to eq(0)

    page.execute_script("window.scrollTo(0, document.body.scrollHeight); document.activeElement.blur()")
    find("[data-testid='fields-to-fix']").click
    expect(page).to have_css("[data-testid='rich-welcome'] .ProseMirror:focus", wait: 5)
    expect(message_and_legend_in_view).to eq([ true, true ])
    expect_typing_at_start_lifts_refusal("welcome")
  end
  end

  # r2-m2 (Axionyx 18:58Z, lot reliquat 09/12) : le refus du lieu d'attente d'une entrée suit l'ENTRÉE, plus son rang. Refus
  # sur l'entrée 2, retrait de l'entrée 1 : le message reste sur l'ancienne entrée 2 (désormais première) et une frappe
  # dans son éditeur le lève, bandeau compris. Avant : clé « entrance_waiting_1 » orpheline, message perdu, bandeau figé.
  # rubocop:disable RSpec/MultipleExpectations -- un seul geste suivi de bout en bout (refus, retrait, frappe)
  it "refus sur l'entrée 2, retrait de l'entrée 1 : le refus suit l'entrée et une frappe le lève" do
    page.current_window.resize_to(1280, 800)
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{site.public_id}"
    within("[data-testid='entrances']") do
      click_button "Ajouter une entrée"
      find("[name='entrance_1[fr]']").fill_in(with: "Quai des livraisons")
    end
    editor = find("[data-testid='rich-entrance_waiting_1'] .ProseMirror", wait: 15)
    page.execute_script("arguments[0].editor.commands.setContent({ type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text: 'q'.repeat(2100) }] }] }, { emitUpdate: true })", editor)
    click_button "Enregistrer"
    expect(page).to have_css("#entrance_waiting_1-error[role='alert']", text: "texte trop long", wait: 10)
    expect(page).to have_css("[data-testid='fields-to-fix']")

    within(all("[data-testid='entrances'] > div.field").first) { click_button "Retirer" }
    expect(page).to have_css("[data-testid='entrances'] > div.field", count: 1)
    expect(find("[name='entrance_0[fr]']").value).to eq("Quai des livraisons")
    expect(page).to have_css("#entrance_waiting_0-error[role='alert']", text: "texte trop long")
    expect(page).to have_css("[data-testid='rich-entrance_waiting_0'] .ProseMirror[aria-invalid='true']")

    find("[data-testid='fields-to-fix']").click
    expect(page).to have_css("[data-testid='rich-entrance_waiting_0'] .ProseMirror:focus", wait: 5)
    page.driver.with_playwright_page { |pw| pw.keyboard.type("Z") }
    expect(page).to have_no_css("#entrance_waiting_0-error")
    expect(page).to have_no_css("[data-testid='rich-entrance_waiting_0'] .ProseMirror[aria-invalid]")
    expect(page).to have_no_css("[data-testid='fields-to-fix']")
  end
  # rubocop:enable RSpec/MultipleExpectations

  # r2-m3 (Axionyx 19:09Z, lot reliquat 09/12) : l'entrée refusée est retirée PENDANT la requête. Le refus qui revient ne
  # désigne plus rien à l'écran : il est ignoré (ni message de champ, ni bandeau, ni lien vers un champ absent) ; r2-m4
  # (19:15Z) : la sauvegarde refusée se dit quand même, par le message général existant.
  # La réponse est retenue 1,5 s dans la page (fetch enveloppé) pour laisser le temps du retrait.
  # rubocop:disable RSpec/MultipleExpectations, RSpec/ExampleLength -- un seul geste suivi de bout en bout (refus en route, retrait, réponse)
  it "refus sur l'entrée 2 retirée pendant la requête : aucun refus de champ, le message général" do
    page.current_window.resize_to(1280, 800)
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{site.public_id}"
    within("[data-testid='entrances']") do
      click_button "Ajouter une entrée"
      find("[name='entrance_1[fr]']").fill_in(with: "Quai des livraisons")
    end
    editor = find("[data-testid='rich-entrance_waiting_1'] .ProseMirror", wait: 15)
    page.execute_script("arguments[0].editor.commands.setContent({ type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text: 'q'.repeat(2100) }] }] }, { emitUpdate: true })", editor)
    page.execute_script(<<~JS)
      const original = window.fetch;
      window.__siteSaves = 0;
      window.fetch = async (...args) => {
        const response = await original(...args);
        const init = args[1] || {};
        if (String(args[0]).includes("/app/admin/sites/") && init.method === "PATCH") {
          window.__siteSaves += 1;
          await new Promise((resolve) => setTimeout(resolve, 1500));
        }
        return response;
      };
    JS
    click_button "Enregistrer"
    within(all("[data-testid='entrances'] > div.field").last) { click_button "Retirer" }
    expect(page).to have_css("[data-testid='entrances'] > div.field", count: 1)
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet unless page.evaluate_script("window.__siteSaves") == 1 }
    # r2-m6 : fin de requête OBSERVÉE (bouton de nouveau actif, aria-disabled depuis r2-m8, attente bornée), jamais un sleep ; puis
    # r2-m4 : le refus se dit par le message général, sans refus de champ ni lien.
    expect(page).to have_css("form button[type='submit'][aria-disabled='false']", text: "Enregistrer", wait: 10)
    expect(page).to have_css("p.flash--alert[role='alert']", text: "Enregistrement impossible : réessayez.")
    expect(page).to have_css("[role='alert']", count: 1)
    expect(page).to have_no_css(".rt-field-error")
    expect(page).to have_no_css("[data-testid='fields-to-fix']")
    expect(site.reload.entrance_list.size).to eq(1)
  end
  # rubocop:enable RSpec/MultipleExpectations, RSpec/ExampleLength

  # r2-m8 (Axionyx 19:22Z, régression de d5825d4a) : le bouton « disabled » pendant la requête perdait le focus clavier.
  # Envoi au clavier : pendant la requête le bouton est aria-disabled et un second Entrée n'envoie rien ; après la
  # réponse, le focus est toujours sur le bouton.
  # rubocop:disable RSpec/MultipleExpectations, RSpec/ExampleLength -- un seul envoi au clavier suivi jusqu'à la réponse
  it "Enregistrer au clavier : un seul envoi, bouton grisé pendant l'envoi, le focus reste sur le bouton après la réponse" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{site.public_id}"
    find("[data-testid='rich-welcome'] .ProseMirror", wait: 15)
    page.execute_script(<<~JS)
      const original = window.fetch;
      window.__siteSaves = 0;
      window.fetch = async (...args) => {
        const init = args[1] || {};
        if (String(args[0]).includes("/app/admin/sites/") && init.method === "PATCH") {
          window.__siteSaves += 1;
          await new Promise((resolve) => setTimeout(resolve, 1500));
        }
        return original(...args);
      };
    JS
    button = find("form button[type='submit']", text: "Enregistrer")
    page.execute_script("arguments[0].focus()", button)
    page.driver.with_playwright_page { |pw| pw.keyboard.press("Enter") }
    expect(page).to have_css("form button[type='submit'][aria-disabled='true']", text: "Enregistrer", wait: 5)
    # r2-m9 : pendant l'envoi, le bouton a l'aspect grisé d'un bouton désactivé (même opacité, même
    # curseur), comparé à un double vraiment « disabled » posé à côté le temps de la mesure.
    looks = page.evaluate_script(<<~JS, button)
      (() => { const b = arguments[0]; const twin = b.cloneNode(true); twin.removeAttribute("aria-disabled"); twin.disabled = true;
        b.after(twin); const pick = (e) => { const c = getComputedStyle(e); return [c.opacity, c.cursor]; };
        const out = { busy: pick(b), disabled: pick(twin) }; twin.remove(); return out; })()
    JS
    expect(looks["busy"]).to eq(looks["disabled"])
    expect(looks["busy"].first.to_f).to be < 1
    page.driver.with_playwright_page { |pw| pw.keyboard.press("Enter") }
    expect(page).to have_content("Modifications enregistrées.", wait: 10)
    expect(page).to have_css("form button[type='submit'][aria-disabled='false']", text: "Enregistrer")
    expect(page.evaluate_script("getComputedStyle(arguments[0]).opacity", button)).to eq("1") # r2-m9 : plus grisé après
    expect(page.evaluate_script("document.activeElement === arguments[0]", button)).to be(true)
    expect(page.evaluate_script("window.__siteSaves")).to eq(1)
  end
  # rubocop:enable RSpec/MultipleExpectations, RSpec/ExampleLength

  # Revue de code sm-m2 (tranchée par Axionyx le 08/12 09h18) : l'éditeur refusé est relié au message (aria-invalid,
  # aria-describedby), pour qui revient au champ ; les deux sont retirés quand le refus est levé.
  it "éditeur refusé : aria-invalid et aria-describedby vers le message, retirés après un enregistrement accepté" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{site.public_id}"
    editor = find("[data-testid='rich-welcome'] .ProseMirror", wait: 15)
    expect([ editor["aria-invalid"], editor["aria-describedby"] ]).to eq([ nil, nil ])
    page.execute_script("arguments[0].editor.commands.setContent({ type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text: 'a'.repeat(2100) }] }] }, { emitUpdate: true })", editor)
    click_button "Enregistrer"
    expect(page).to have_css("[data-testid='rich-welcome'] .ProseMirror[aria-invalid='true'][aria-describedby='welcome-error']", wait: 10)
    expect(page).to have_css("#welcome-error[role='alert']", text: "texte trop long")

    editor = find("[data-testid='rich-welcome'] .ProseMirror")
    page.execute_script("arguments[0].editor.commands.setContent({ type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text: 'Bienvenue' }] }] }, { emitUpdate: true })", editor)
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(page).to have_no_css("#welcome-error")
    editor = find("[data-testid='rich-welcome'] .ProseMirror")
    expect([ editor["aria-invalid"], editor["aria-describedby"] ]).to eq([ nil, nil ])
  end
end
