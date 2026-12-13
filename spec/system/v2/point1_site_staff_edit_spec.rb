# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-1 (employés déclarés, source de la liste d'urgence), URG-01, ADM-10 ; décision d'Axionyx du
# 03/12, 02h46 (le testeur ne trouvait aucun moyen à l'écran de modifier un employé déclaré) : modification EN LIGNE du nom
# et du service, même droit que « Déclarer », journalisée (site_staff.updated) ; Échap ANNULE la modification (rien
# n'est envoyé, le focus revient sur « Modifier ») ; cibles ≥ 44 px, au clavier. Un rôle sans le droit n'a ni l'écran ni
# de bouton « Modifier ».
RSpec.describe "Employés déclarés : modifier en ligne (V2-1)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:staff) { with_tenant(acme) { create(:site_staff, site: site, name: "Paul Durand", department: "Logistique") } }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def field(label) = find("input[aria-label='#{label}']")
  def no_field?(label) = page.has_no_css?("input[aria-label='#{label}']")

  def row = find("[data-testid='site-staff-rows'] tr[data-staff='#{staff.public_id}']")

  it "modifie le service de Paul Durand : la liste, la liste d'urgence et le journal le montrent" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/site_staff"
    within(row) { click_button "Modifier" }
    within(row) do
      expect(field("Service : Paul Durand").value).to eq("Logistique")
      field("Service : Paul Durand").fill_in(with: "Atelier")
      click_button "Enregistrer"
    end
    expect(page).to have_css("[data-testid='site-staff-rows'] tr", text: "Atelier")
    expect([ no_field?("Service : Paul Durand"), with_tenant(acme) { staff.reload.department } ]).to eq([ true, "Atelier" ])
    sizes = page.evaluate_script(%q{Array.from(document.querySelectorAll("[data-testid='site-staff-rows'] button")).map((b) => Math.round(b.getBoundingClientRect().height))})
    expect(sizes).to all(be >= 44)
    expect_accessible("employés déclarés, modification en ligne")

    within("nav.sidebar") { click_link "Urgence" }
    expect(page).to have_css("tr", text: "Paul Durand")
    expect(page).to have_css("tr", text: "Atelier")

    within("nav.sidebar") { click_link "Journal" }
    expect(page).to have_css("tr", text: "Employé déclaré modifié")
    expect(page).to have_css("tr", text: "Service")
  end

  it "Échap annule la modification : rien n'est envoyé, le focus revient sur « Modifier »" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/site_staff"
    within(row) { click_button "Modifier" }
    expect(page.evaluate_script("document.activeElement.getAttribute('aria-label')")).to eq("Nom : Paul Durand")
    field("Nom : Paul Durand").send_keys([ :control, "a" ], "Paul Dupont")
    field("Nom : Paul Durand").send_keys(:escape)
    expect(no_field?("Nom : Paul Durand")).to be(true)
    expect(page).to have_css("[data-testid='site-staff-rows'] tr", text: "Paul Durand")
    expect(page.evaluate_script("document.activeElement.textContent.trim()")).to eq("Modifier")
    expect(with_tenant(acme) { [ staff.reload.name, AuditEvent.where(action: "site_staff.updated").count ] }).to eq([ "Paul Durand", 0 ])
  end

  it "au clavier seul : Tab jusqu'à « Modifier », Entrée, saisie, Entrée enregistre" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/site_staff"
    within(row) { find_button("Modifier").send_keys(:enter) }
    field("Nom : Paul Durand").send_keys([ :control, "a" ], "Paul Dupont", :enter)
    expect(page).to have_css("[data-testid='site-staff-rows'] tr", text: "Paul Dupont")
    expect(with_tenant(acme) { staff.reload.name }).to eq("Paul Dupont")
  end

  it "en allemand et en anglais : « Bearbeiten », « Edit » et les libellés des champs" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/site_staff"
    { "DE" => [ "Bearbeiten", "Abteilung von Paul Durand" ], "EN" => [ "Edit", "Department of Paul Durand" ] }.each do |lang, (edit, label)|
      find("[data-testid='language-select']").select(lang)
      within(row) { click_button edit }
      within(row) { expect(field(label).value).to eq("Logistique") }
      field(label).send_keys(:escape)
    end
  end

  it "un rôle sans le droit de déclarer (sécurité) : écran non accessible, aucun bouton « Modifier »" do
    sign_in_through_ui("c.rossi")
    visit "/app#/admin/site_staff"
    expect(page).to have_content("Cet écran n'est pas accessible avec votre rôle.")
    expect(page).to have_no_button("Modifier")
  end
end
