# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-07, KIO-05, V2 point 15. Regeste de a9999f5e par Axionyx (02/12 20h04) : N1 menus
# touchables à 390 (au-dessus de la barre du bas), N2 Comparer voit la mise en forme, N3 message selon l'état réel
# (« Actif » décoché), N4 avis amené à l'écran, N5 remettre en vigueur = nouvelle version, N6 e-mail choisi amené à
# l'écran à 390 et 768.
RSpec.describe "Règlements et e-mails : regeste du 02/12 20h04", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:para) { ->(content, attrs = nil) { { "type" => "paragraph", "attrs" => attrs, "content" => content }.compact } }
  let(:text) { ->(value, marks = nil) { { "type" => "text", "text" => value, "marks" => marks }.compact } }

  let!(:v1) do
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: true).tap do |p|
        p.update_columns(body_format: "rt1", body_doc_i18n: { "fr" => { "type" => "doc", "content" => [ para.([ text.("Port du casque") ]) ] } }) # rubocop:disable Rails/SkipsModelValidations -- version d'origine
        create(:signature, policy: p, visitor: create(:visitor))
      end
    end
  end

  before { map_groups!(acme) }

  def in_viewport?(selector)
    page.evaluate_script(<<~JS)
      (() => { const r = document.querySelector(#{selector.to_json}).getBoundingClientRect();
               return r.top >= 0 && r.bottom <= window.innerHeight; })()
    JS
  end

  it "N2, N4, N5 : italique seul visible à la comparaison ; avis à l'écran ; ancienne version remise en vigueur par une nouvelle" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- geste entier
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{v1.public_id}"
    editor = find(".rt-editor .ProseMirror", match: :first)
    editor.find("p", match: :first).click
    editor.send_keys(:end, [ :shift, :home ], [ :control, "i" ]) # tout le paragraphe en italique : mise en forme seule
    expect(editor).to have_css("em", text: "Port du casque")
    accept_confirm(/signer de nouveau/) { click_button "Enregistrer" }
    expect(page).to have_css("[data-testid=policy-saved]", text: "Version n°2 créée et en vigueur à la prochaine publication")
    expect(in_viewport?("[data-testid=policy-saved]")).to be(true) # N4
    within("[data-testid=policy-compare]") do # N2
      expect(page).to have_no_css("[data-testid=policy-compare-same]")
      expect(page).to have_css("[data-testid=policy-diff-format]", text: /Port du casque.*normale → italique/)
    end

    visit "/app#/admin/policies/#{v1.public_id}"
    expect(page).to have_css("[data-testid=policy-superseded]")
    accept_confirm(/crée la version n°3.*signer de nouveau.*reste inchangée/m) { click_button "Remettre cette version en vigueur" } # N5
    expect(page).to have_css("[data-testid=policy-saved]", text: "Version n°3 créée à partir de la n°1 et en vigueur")
    expect(in_viewport?("[data-testid=policy-saved]")).to be(true)
    with_tenant(acme) do
      v3 = Policy.current_for("safety")
      expect(v3.version).to eq(3)
      expect(v3.rich_document("fr").to_h).to eq(v1.reload.rich_document("fr").to_h)
      expect(v1.active).to be(false)
    end
  end

  it "N3 : « Actif » décoché dit que plus rien ne sera en vigueur, et l'écran le dit après" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{v1.public_id}"
    uncheck "Actif"
    message = accept_confirm { click_button "Enregistrer" }
    expect(message).to include("plus aucun règlement")
    expect(message).not_to include("signer de nouveau")
    expect(page).to have_css("[data-testid=policy-saved]", text: "à la prochaine publication, aucun règlement de ce type ne sera en vigueur")
    expect(page).to have_css("[data-testid=policy-none-in-force]")
    expect(with_tenant(acme) { Policy.where(kind: "safety", active: true).count }).to eq(0)
  end

  context "with a 390 px phone" do # N1, N6 au téléphone
    before { driven_by :mobile }

    it "N1 : les entrées du menu Données sont touchables, au-dessus de la barre du bas" do
      sign_in_through_ui("b.keller")
      visit "/app#/admin/policies/#{v1.public_id}"
      within(find(".rt-ribbon", match: :first)) { find("button[aria-expanded]", text: "Données", match: :first).click }
      hit = page.evaluate_script(<<~JS)
        (() => { const items = [...document.querySelectorAll(".rt-popover [role=menuitem], .rt-popover button")];
                 return items.map(i => { const r = i.getBoundingClientRect();
                   const el = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
                   return !!el && (el === i || i.contains(el)) && r.bottom <= window.innerHeight; }); })()
      JS
      expect(hit).not_to be_empty
      expect(hit).to all(be(true))
    end

    it "N6 : choisir un e-mail amène son éditeur à l'écran" do
      sign_in_through_ui("b.keller")
      visit "/app#/admin/email_templates"
      find("button.email-list-item", text: "Colis reçu").click
      expect(page).to have_css(".email-form-title", text: "Colis reçu")
      expect(in_viewport?(".email-form-title")).to be(true)
    end
  end

  context "with a 768 px tablet" do
    before { driven_by :tablet_portrait_768 }

    it "N6 : choisir un e-mail amène son éditeur à l'écran" do
      sign_in_through_ui("b.keller")
      visit "/app#/admin/email_templates"
      find("button.email-list-item", text: "Colis reçu").click
      expect(page).to have_css(".email-form-title", text: "Colis reçu")
      expect(in_viewport?(".email-form-title")).to be(true)
    end
  end
end
