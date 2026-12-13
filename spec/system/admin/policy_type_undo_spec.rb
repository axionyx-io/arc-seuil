# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-07, KIO-05, V2 point 15 (P6 : signatures intactes), contrôle du code de f4c0cbd3 (m3). Ouvrir
# une version SIGNÉE dans l'éditeur, taper, annuler (Ctrl+Z), enregistrer : rien n'a changé à l'écran, donc ni version
# suivante ni nouvelle signature demandée. Version d'avant la V2 (Markdown converti à la lecture) et version rt1.
RSpec.describe "Règlement signé : frappe puis annulation, enregistré sans changement (m3)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:markdown) { "## Alarme\n\nSuivez les **issues** de *secours*.\n\n- Casque\n- Gilet\n\n1. Badge\n2. Accueil\n\nVoir [plan](https://example.com/plan)." }

  before { map_groups!(acme) }

  def signed(policy)
    with_tenant(acme) { policy.tap { |p| create(:signature, policy: p, visitor: create(:visitor)) } }
  end

  def type_undo_save(policy)
    visit "/app#/admin/policies/#{policy.public_id}"
    editor = find(".rt-editor .ProseMirror", match: :first)
    editor.find("p", match: :first).click
    editor.send_keys(:end, "xyz")
    expect(editor).to have_text("xyz")
    3.times { editor.send_keys([ :control, "z" ]) }
    expect(editor).to have_no_text("xyz")
    click_button "Enregistrer"
    expect(page).to have_css("[role=status]")
  end

  it "version Markdown d'avant la V2 : aucune version suivante" do
    policy = signed(with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => markdown }) })
    sign_in_through_ui("b.keller")
    type_undo_save(policy)
    expect(with_tenant(acme) { Policy.where(kind: "safety").count }).to eq(1)
    expect(policy.reload).to have_attributes(active: true, body_format: "markdown")
  end

  it "version rt1 : aucune version suivante" do
    policy = with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => markdown }) }
    policy = with_tenant(acme) { policy.revise!(body_doc_i18n: { "fr" => policy.rich_document("fr").to_h }) }
    policy = signed(policy)
    before = with_tenant(acme) { Policy.where(kind: "safety").count }
    sign_in_through_ui("b.keller")
    type_undo_save(policy)
    expect(with_tenant(acme) { Policy.where(kind: "safety").count }).to eq(before)
    expect(with_tenant(acme) { Policy.current_for("safety") }).to eq(policy)
  end
end
