# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-04 (droit d'accès et d'effacement, dans l'entité courante). Parcours dans l'interface :
# l'écran était livré sans route (page vide, trouvé à l'étape 3 de l'interface) ; il est atteint depuis le menu,
# retrouve la personne, propose l'export JSON et PDF, et efface après confirmation explicite.
RSpec.describe "Administration : demandes des personnes (RGPD-04)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:marie) { with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA") } }

  before { map_groups!(acme) }

  it "retrouve la personne depuis le menu, propose les deux exports, puis efface après confirmation" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Demandes des personnes" }
    expect(page).to have_css("[data-testid='data-subjects']")
    fill_in "Nom, nom complet ou entreprise (en entier)", with: "Curie"
    click_button "Rechercher"
    row = find("[data-testid='subject-rows'] tr", text: "Marie Curie")
    expect(row).to have_link("Exporter ses données (JSON)", href: "/app/admin/data_subjects/#{marie.public_id}/export")
    expect(row).to have_link("Exporter en PDF", href: "/app/admin/data_subjects/#{marie.public_id}/export.pdf")
    # Exports SUIVIS avec la session du navigateur : le JSON et le PDF contiennent bien la personne.
    json, pdf = %w[export export.pdf].map do |name|
      page.driver.with_playwright_page do |pw|
        pw.context.request.get(URI.join(page.current_url, "/app/admin/data_subjects/#{marie.public_id}/#{name}").to_s)
      end
    end
    expect([ json.status, JSON.parse(json.body).dig("identity", "last_name") ]).to eq([ 200, "Curie" ])
    expect(PDF::Reader.new(StringIO.new(pdf.body)).pages.map(&:text).join).to include("Curie").and include("Radium SA")
    accept_prompt(with: "EFFACER") { row.click_button("Effacer") }
    expect(page).to have_css("[role=status]", text: "Données effacées.")
    expect(with_tenant(acme) { Visitor.exists?(marie.id) }).to be(false)
  end
end
