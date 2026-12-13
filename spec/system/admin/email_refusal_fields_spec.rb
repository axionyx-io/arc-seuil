# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ACC-01 (WCAG 3.3.1), V2 point 15 (e-mails). Revue de code de ee4c52fa (lot après livraison, Axionyx
# 09/12 09h26) : eb-m1 — objet et corps refusés ensemble, chaque phrase à SON champ ; eb-m2 — un corps refusé à l'APERÇU
# est marqué et amené comme à l'enregistrement ; eb-m3 — un refus qui ne vise ni l'objet ni le corps reste en bas, sans
# marque. Lot du 11/12, item 13 : le libellé « Objet » est amené avec son message. Revue gt-m2 (revue de code 34e35619) : pour un refus qui n'est pas « trop long », le curseur reste où il était.
RSpec.describe "E-mails : chaque refus à son champ (eb-m1, eb-m2, eb-m3, gt-m2)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    sign_in_through_ui("b.keller")
    visit "/app#/admin/email_templates"
    find("nav.email-list", wait: 15).click_button("Invitation au visiteur")
  end

  def body_editor = find("[data-testid='rich-email_body'] .ProseMirror", text: "Bonjour", wait: 10)

  def lengthen_body
    page.execute_script(<<~JS, body_editor)
      const paragraphs = Array.from({ length: 420 }, (_, i) => ({ type: "paragraph", content: [{ type: "text", text: `Ligne ${i} `.padEnd(50, "x") }] }));
      const doc = arguments[0].editor.getJSON(); doc.content.push(...paragraphs);
      arguments[0].editor.chain().setContent(doc, { emitUpdate: true }).run();
    JS
    expect(page).to have_css(".ProseMirror", text: "Ligne 419")
  end

  def save
    find("button", text: "Enregistrer", exact_text: true).scroll_to(:center)
    accept_confirm { click_button "Enregistrer" }
  end

  # Sous le bandeau éventuel ET la barre, entier dans la fenêtre, au premier plan à son bord haut (lot du 11/12, item 13 :
  # le nom du champ refusé est amené avec son message, limite bs-m3).
  def in_view?(selector)
    script = "(() => { const m = document.querySelector(#{selector.to_json}); if (!m) return false; const r = m.getBoundingClientRect(); " \
             "const top = Math.max(0, ...['.seuil-demo-banner', '.topbar'].map((s) => document.querySelector(s)).filter(Boolean)" \
             ".map((e) => e.getBoundingClientRect().bottom)); const hit = document.elementFromPoint(r.left + r.width / 2, r.top + 1); " \
             "return r.top >= top && r.bottom <= innerHeight && !!hit && m.contains(hit); })()"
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

  it "objet ET corps refusés : la phrase de l'objet à l'objet, celle du corps au corps, l'objet amené d'abord (eb-m1)" do
    subject_field = find("#email-subject", wait: 10)
    subject_field.click
    subject_field.send_keys("Visite {{inconnu}}")
    lengthen_body
    save
    expect(find("#email_subject-error", wait: 10).text).to eq("Variables inconnues : inconnu")
    body_message = find("#email_body-error").text
    expect(body_message).to match(/\ACorps de l'e-mail \(FR\)\p{Zs}?:\p{Zs}texte trop long/)
    expect(body_message).not_to include("Variables inconnues")
    expect(page).to have_css("#email-subject[aria-invalid='true']")
    expect(page).to have_css("[data-testid='rich-email_body'] .ProseMirror[aria-invalid='true']")
    expect(page).to have_css("#email-subject:focus", wait: 10)
    expect([ in_view?("label[for='email-subject']"), in_view?("#email_subject-error") ]).to eq([ true, true ])
    expect(page).to have_no_css("p.flash--alert[role='alert']:not(.rt-field-error)")
  end

  it "corps trop long à l'APERÇU : dit au-dessus du corps, corps marqué et focalisé, pas en bas (eb-m2)" do
    lengthen_body
    find("button", text: "Aperçu", exact_text: true).scroll_to(:center)
    click_button "Aperçu"
    expect(find("#email_body-error", wait: 10).text).to match(/texte trop long/)
    expect(page).to have_css("[data-testid='rich-email_body'] .ProseMirror[aria-invalid='true'][aria-describedby~='email_body-error']")
    expect(page).to have_css("[data-testid='rich-email_body'] .ProseMirror:focus", wait: 10)
    expect(page).to have_no_css("p.flash--alert[role='alert']:not(.rt-field-error)")
    expect(page).to have_no_css("[data-testid='email-preview']")
  end

  it "refus qui ne vise ni l'objet ni le corps : en bas, aucun champ marqué (eb-m3)" do
    allow_any_instance_of(EmailTemplate).to receive(:save) do |record| # rubocop:disable RSpec/AnyInstance
      record.errors.add(:base, :invalid, message: "Refus général du modèle.")
      false
    end
    body_editor
    save
    expect(page).to have_css("p.flash--alert[role='alert']:not(.rt-field-error)", text: "Refus général du modèle.", wait: 10)
    expect(page).to have_no_css("#email_body-error")
    expect(page).to have_no_css("#email_subject-error")
    expect(page).to have_no_css("[aria-invalid='true']")
  end

  # Les blocs obligatoires sont protégés par l'éditeur : le refus « autre que trop long » est imposé côté serveur.
  it "corps refusé pour une autre raison que « trop long » : corps amené, curseur laissé où il était (gt-m2)" do
    allow_any_instance_of(EmailTemplate).to receive(:save).and_return(false) # rubocop:disable RSpec/AnyInstance
    allow_any_instance_of(EmailTemplate).to receive(:refused_fields) # rubocop:disable RSpec/AnyInstance
      .and_return([ { field: "body", messages: [ "Blocs obligatoires manquants : QR d'arrivée" ] } ])
    page.execute_script(<<~JS, body_editor)
      arguments[0].editor.chain().focus("end").run(); arguments[0].blur();
    JS
    save
    expect(find("#email_body-error", wait: 10).text).to eq("Blocs obligatoires manquants : QR d'arrivée")
    expect(page).to have_css("[data-testid='rich-email_body'] .ProseMirror:focus", wait: 10)
    expect(caret_offset).to be > 0
  end
end
