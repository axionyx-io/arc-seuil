# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-07 (nombre de participants porté au nombre de visiteurs importés, audit neutre du 26/11).
RSpec.describe "Back-office : visite de groupe importée d'une liste (VIS-07)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "importe un CSV, signale la ligne refusée et crée la visite avec les visiteurs valables" do
    sign_in_through_ui("a.martin")
    visit "/app#/visits/new"
    select "Groupe", from: "Type de visite"
    attach_file "Importer une liste (CSV ou Excel, 500 lignes au plus)", Rails.root.join("spec/fixtures/files/groupe.csv")
    expect(page).to have_css("[data-testid='import-message']", text: "Visiteurs importés : 2.")
    expect(page).to have_css("[data-testid='import-errors']", text: "Ligne 3")
    # Audit neutre du 26/11 : « Nombre de participants » restait à 1 après l'import.
    expect(page).to have_field("Nombre de participants", with: "2")
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Irène Joliot")
    stored = with_tenant(acme) { Visit.sole.visitors.order(:id).map { |v| [ v.last_name, v.phone ] } }
    expect(stored).to eq([ [ "Curie", "+41 21 555 55 55" ], [ "Joliot", nil ] ]) # téléphone importé conservé (relecture b18)
    expect(with_tenant(acme) { Visit.sole.participants_count }).to eq(2)
  end
end
