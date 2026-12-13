# frozen_string_literal: true

# E-mails : OBJET refusé par le serveur, dit, marqué et amené comme le corps (lot après livraison, Axionyx 09/12 09h26),
# en Chromium (spec/system/admin/email_subject_refusal_spec.rb) et en WebKit (spec/system/webkit/email_subject_refusal_spec.rb).
# Refus atteint au geste : « {{inconnu}} » tapé dans l'objet (donnée inconnue de l'e-mail).
RSpec.shared_examples "objet d'e-mail refusé, marqué et amené" do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
  end

  def subject_message_below_sticky?
    script = <<~JS
      (() => { const m = document.getElementById('email_subject-error'); if (!m) return false; const r = m.getBoundingClientRect();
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

  [ [ 1280, 800 ], [ 390, 844 ] ].product([ true, false ]).each do |(width, height), demo|
    # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- un geste entier : saisie, refus, message, marque, vue
    it "#{width} px (bandeau démo : #{demo}) : donnée inconnue dans l'objet, message au-dessus de l'objet, objet marqué et focalisé, sous la barre" do
      allow(Seuil::Demo).to receive(:enabled?).and_return(demo)
      page.current_window.resize_to(width, height)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/email_templates"
      find("nav.email-list", wait: 15).click_button("Invitation au visiteur")
      subject_field = find("#email-subject", wait: 10)
      subject_field.click
      subject_field.send_keys("Votre visite {{inconnu}}")
      expect(subject_field).to have_text("{{inconnu}}")
      find("button", text: "Enregistrer", exact_text: true).scroll_to(:center)
      accept_confirm { click_button "Enregistrer" }
      message = find("#email_subject-error", wait: 10)
      expect(message.text).to eq("Variables inconnues : inconnu")
      expect(page).to have_css("#email-subject[aria-invalid='true'][aria-describedby~='email_subject-error']")
      expect(page).to have_css("#email-subject:focus", wait: 10)
      expect(subject_message_below_sticky?).to be(true), "message hors de vue ou sous la barre (#{width} px)"
      # Rien d'autre : le corps n'est pas marqué, aucun bandeau en bas.
      expect(page).to have_no_css("#email_body-error")
      expect(page).to have_no_css("[data-testid='rich-email_body'] .ProseMirror[aria-invalid]")
      expect(page).to have_no_css("p.flash--alert[role='alert']:not(.rt-field-error)")
      # Corrigé : le message tombe dès la saisie (comme les Textes du Studio, revue ap-m5).
      subject_field.send_keys(:backspace)
      expect(page).to have_no_css("#email_subject-error")
      expect(page).to have_no_css("#email-subject[aria-invalid]")
    end
    # rubocop:enable RSpec/ExampleLength, RSpec/MultipleExpectations
  end
end
