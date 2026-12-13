# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-13 : l'administrateur demande un document pour un type ; le visiteur ouvre le lien, répond et
# dépose son attestation ; la réception voit la réponse et le lien de téléchargement sur la fiche de la visite.
RSpec.describe "Questionnaire de pré-visite et documents (VIS-13)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:form_field, visitor_type: VisitorType.find_by!(key: "contractor"), key: "vehicule", kind: "text",
                          label_i18n: { "fr" => "Plaque du véhicule" })
    end
  end

  it "règle les documents demandés dans l'administration" do
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link "Intervenant" }
    within("[data-testid='pre-visit']") do
      check "Questionnaire de pré-visite (champs personnalisés du formulaire)"
      click_button "Demander un document"
      fill_in_advanced "Identifiant interne (proposé d'après le nom ; minuscules, chiffres, « _ »)", with: "assurance"
      fill_in "Document demandé n° 1 (FR)", with: "Attestation d'assurance"
    end
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    type = with_tenant(acme) { VisitorType.find_by!(key: "contractor") }
    expect([ type.questionnaire, type.document_requests ])
      .to eq([ true, [ { "key" => "assurance", "label_i18n" => { "fr" => "Attestation d'assurance" }, "required" => true } ] ])
  end

  it "fait répondre et déposer le document par lien, puis le montre à la réception", :midday do
    participation = with_tenant(acme) do
      type = VisitorType.find_by!(key: "contractor")
      type.update!(questionnaire: true, document_requests: [ { "key" => "assurance", "label_i18n" => { "fr" => "Attestation d'assurance" }, "required" => true } ])
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: 2.hours.from_now, host_user: create(:user, login: "x.hote", name: "Xavier Hôte"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Léa", last_name: "Monteuse", email: "lea@elec.example"))
    end
    token = with_tenant(acme) { VisitLink.issue!(visit: participation.visit, visitor: participation.visitor, purpose: "questionnaire", uses: 5) }.last
    attestation = Rails.root.join("tmp/attestation-test.pdf")
    File.binwrite(attestation, "%PDF-1.4\n% attestation fictive\n" + ("x" * 200))

    visit "/visit/#{token}"
    fill_in "Plaque du véhicule", with: "VD 123 456"
    attach_file "Attestation d'assurance *", attestation
    click_button "Envoyer"
    expect(page).to have_css("[data-testid='questionnaire-done']")

    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" }
    find("[data-testid='registry'] a, table a", match: :first, text: /\d{2}:\d{2}/).click
    within("[data-testid='questionnaires']") do
      expect(page).to have_content("Plaque du véhicule").and have_content("VD 123 456")
      expect(page).to have_css("[data-testid='document-download']", text: "Télécharger")
    end
  ensure
    FileUtils.rm_f(attestation) if attestation
  end
end
