# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (éditeur riche), ACC-01 (WCAG 3.3.1 identification des erreurs). Lot du 11/12,
# item 13 (limite bs-m3 du regeste 70ece389, relecture2 08/12 16h12) : « Règlement texte vide : message à l'écran sous
# Enregistrer, éditeur et légende au-dessus de l'écran (non amenés) ». Le refus du TEXTE est désormais posé sur
# l'éditeur (field body) ; légende, message et éditeur focalisé sont amenés sous ce qui est collé en haut.
RSpec.describe "Règlement : refus du texte, légende de l'éditeur à l'écran", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:policy) do
    with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, body_i18n: { "fr" => "Port du casque obligatoire." }) }
  end

  before { map_groups!(acme) }

  # Sous le bandeau éventuel ET la barre du haut, entier dans la fenêtre, au premier plan à son bord haut.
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

  [ [ 1280, 800 ], [ 390, 844 ] ].each do |width, height|
    it "#{width} px : FR vidé puis Enregistrer : message sur l'éditeur, légende et message à l'écran, focus dans l'éditeur ; une frappe lève le refus" do
      page.current_window.resize_to(width, height)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/policies/#{policy.public_id}"
      editor = find("[data-testid='rich-policy_body'] .ProseMirror", wait: 15)
      editor.click
      editor.send_keys([ :control, "a" ], :backspace)
      page.execute_script("window.scrollTo(0, document.body.scrollHeight)") # Enregistrer en bas : éditeur hors de vue
      click_button "Enregistrer"

      expect(page).to have_css("#policy_body-error[role=alert]", text: "Le texte en FR (langue de référence) est vide", wait: 10)
      expect(page).to have_no_css("[data-testid=policy-error]")
      expect(page).to have_css("[data-testid='rich-policy_body'] .ProseMirror:focus", wait: 5)
      expect([ in_view?("[data-testid='rich-policy_body'] > legend"), in_view?("#policy_body-error") ]).to eq([ true, true ])
      expect(page).to have_css("[data-testid='rich-policy_body'] .ProseMirror[aria-invalid=true][aria-describedby=policy_body-error]")

      page.driver.with_playwright_page { |pw| pw.keyboard.type("Casque") }
      expect(page).to have_no_css("#policy_body-error")
      expect(with_tenant(acme) { policy.reload.version }).to eq(1)
    end
  end
end
