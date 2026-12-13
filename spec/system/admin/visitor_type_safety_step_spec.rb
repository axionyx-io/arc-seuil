# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (geste tôt de relecture2 du 08/12, décision d'Axionyx du 08/12 06h05), KIO-12,
# V2-14. Des consignes de sécurité saisies pour un type dont le parcours PUBLIÉ n'a pas l'écran « Consignes ou vidéo de
# sécurité » ne seraient montrées à personne : la fiche du type le dit sous « Consignes de sécurité », avec un lien vers le
# Studio › Parcours ; rien n'est ajouté au parcours. Écran présent : aucun avertissement.
RSpec.describe "Fiche du type : consignes sans écran Consignes dans le parcours publié", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def open_type(name)
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link name }
    expect(page).to have_css("[data-testid='safety'] .ProseMirror", wait: 15)
  end

  def safety_text!(type_key)
    with_tenant(acme) { VisitorType.find_by!(key: type_key).update!(safety_text_i18n: { "fr" => "Casque obligatoire." }) }
  end

  it "parcours publié SANS l'écran (Intervenant par défaut) : avertissement et lien vers le Studio › Parcours, parcours inchangé" do
    safety_text!("contractor")
    KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
    open_type("Intervenant")
    warning = find("[data-testid='safety'] [data-testid='safety-step-missing']")
    expect(warning.text).to include("n'est montré que si l'écran « Consignes ou vidéo de sécurité » est dans le parcours de ce type")
    expect(warning).to have_link("Ajouter l'écran dans le Studio › Parcours", href: %r{/admin/studio\?tab=journeys&type=})
    expect_accessible("/admin/visitor_types/:id (consignes sans écran Consignes)")
    warning.click_link("Ajouter l'écran dans le Studio › Parcours")
    expect(page).to have_css(".studio-kiosks", wait: 15)
    expect(with_tenant(acme) { VisitorType.find_by!(key: "contractor").flow }).not_to include("safety") # rien d'ajouté
  end

  it "parcours publié AVEC l'écran : aucun avertissement" do
    with_tenant(acme) do # parcours E6 : brouillon du Studio avec l'écran, puis publié
      type = VisitorType.find_by!(key: "contractor")
      type.update!(safety_text_i18n: { "fr" => "Casque obligatoire." })
      JourneyVersion.draft_for(type).save_draft!(Journey::Legacy.document_for(%w[identity host form policy tasks safety summary], []))
    end
    KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
    open_type("Intervenant")
    expect(page).to have_css("[data-testid='safety'] legend", text: "Consignes")
    expect(page).to have_no_css("[data-testid='safety-step-missing']")
  end

  # Revue sf-m1 du 08/12, tranché par Axionyx 06h32 : sans consigne ni vidéo, rien ne serait montré, rien à dire ; dès
  # qu'une consigne est saisie (avant même l'enregistrement), l'avertissement apparaît.
  it "type sans consigne ni vidéo, parcours sans l'écran : aucun avertissement ; une consigne tapée le fait paraître" do
    KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
    open_type("Intervenant")
    expect(page).to have_css("[data-testid='safety'] legend")
    expect(page).to have_no_css("[data-testid='safety-step-missing']")
    editor = find("[data-testid='safety'] .ProseMirror")
    editor.click
    editor.send_keys("Casque obligatoire.")
    expect(page).to have_css("[data-testid='safety-step-missing']", wait: 5)
  end

  # Geste de relecture2 du 08/12 06h42 (ROUGE) : le lien ouvrait le Studio sur le type « Visiteur » ; on aurait ajouté
  # l'écran au mauvais type. L'onglet Parcours lit ?type= à l'ouverture et au retour arrière ; un type inconnu retombe
  # sur le premier, avec un message.
  it "le lien ouvre le Studio › Parcours sur CE type (Intervenant), retour arrière compris ; type inconnu : premier type et message" do
    safety_text!("contractor")
    open_type("Intervenant")
    contractor = with_tenant(acme) { VisitorType.find_by!(key: "contractor") }
    find("[data-testid='safety-step-missing']").click_link("Ajouter l'écran dans le Studio › Parcours")
    expect(page).to have_css("section.studio-work[data-tab='journeys'] [data-testid='journey-type']", wait: 15)
    shown = [ find("[data-testid='journey-type']").value,
              page.evaluate_script("document.querySelector(\"[data-testid='journey-type']\").selectedOptions[0].text") ]
    expect(shown).to eq([ contractor.public_id, "Intervenant" ])
    expect(page).to have_css("[data-id='tasks']") # parcours de l'Intervenant affiché (liste de tâches, VIS-11)

    visit "/app#/admin/studio?tab=journeys&type=inconnu"
    expect(page).to have_css("[data-testid='journey-live']", text: "n'existe pas pour cette entité", wait: 15)
    expect(find("[data-testid='journey-type']").value).not_to eq(contractor.public_id)
    find("[data-testid='journey-type']").select("Livreur")
    expect(page).to have_no_css("[data-testid='journey-live']", text: "n'existe pas pour cette entité")
    page.go_back
    expect(page).to have_css("[data-testid='journey-type']", wait: 15)
    expect(find("[data-testid='journey-type']").value).to eq(contractor.public_id)
  end
end
