# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-07, V2 point 15. Revue de 3fceb0e8 (l7, Axionyx et Axionyx 03h44) : dans Règlements, un
# clic du menu quittait l'écran et perdait le texte non enregistré sans question. Même garde que l'écran des e-mails :
# la question vient, « Annuler » garde l'écran et le texte, « OK » part ; une fois enregistré, on part sans question.
RSpec.describe "Règlements : quitter avec un texte non enregistré", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  def editor = find(".rt-editor .ProseMirror", match: :first)

  it "demande avant de quitter par le menu, garde le texte si l'on reste, et ne demande plus après l'enregistrement" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- un seul geste, rester puis enregistrer puis partir
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    fill_in "Titre (FR)", with: "Règles de la maison"
    editor.click
    editor.send_keys("Texte à ne pas perdre")

    message = dismiss_confirm { within("nav.sidebar") { click_link "Règlements" } }
    expect(message).to eq("Quitter sans enregistrer ? Le règlement modifié et non enregistré sera perdu.")
    expect(editor).to have_text("Texte à ne pas perdre")
    expect(page).to have_no_link("Nouveau règlement")

    click_button "Enregistrer"
    expect(page).to have_css("[data-testid='policy-preview']", text: "Texte à ne pas perdre")
    within("nav.sidebar") { click_link "Règlements" } # enregistré : aucune question (sinon Capybara lève « modal inattendu »)
    expect(page).to have_link("Nouveau règlement")
  end

  # l11 (Axionyx et Axionyx 03h53) : la garde couvre aussi la case Actif et le passage d'une version à l'autre (même
  # route /admin/policies/:id : retour arrière du navigateur, adresse tapée).
  it "demande avant de changer de version avec la case Actif modifiée, et reste sur la version ouverte si l'on annule" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- un seul geste, aller puis revenir
    old, current = with_tenant(acme) do
      [ create(:policy, kind: "internal", version: 1, active: false), create(:policy, kind: "internal", version: 2, active: true) ]
    end
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{old.public_id}"
    click_link "Ouvrir la version n°2 (à modifier)"
    expect(page).to have_current_path(%r{#/admin/policies/#{current.public_id}\z}, url: true)
    uncheck "Actif"

    message = dismiss_confirm { page.go_back }
    expect(message).to eq("Quitter sans enregistrer ? Le règlement modifié et non enregistré sera perdu.")
    expect(page).to have_current_path(%r{#/admin/policies/#{current.public_id}\z}, url: true)
    expect(page).to have_unchecked_field("Actif")

    check "Actif" # revenu à l'état enregistré : on change de version sans question
    page.go_back
    expect(page).to have_css("[data-testid='policy-superseded']")
  end
end
