# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : REC-10 (modèles d'étiquette personnalisables : champs, logo, photo ; impression conditionnelle
# selon le type) : l'administrateur compose le modèle du type « Intervenant » (champs et ordre), en lit l'aperçu PDF,
# l'enregistre avec l'impression à l'arrivée ; l'étiquette d'un intervenant présent, imprimée depuis « Sur site », suit
# ensuite ce modèle (fichier téléchargé et lu).
RSpec.describe "Parcours : modèle d'étiquette d'un type de visiteur (REC-10)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      contractor = VisitorType.install_defaults!.find { |t| t.key == "contractor" }
      visit = create(:visit, site: site, visitor_type: contractor, host_user: create(:user, login: "d.favre", name: "David Favre"), scheduled_at: Time.current)
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner", company: "Atome SA")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: Time.current)
    end
  end

  def follow(href)
    page.driver.with_playwright_page do |pw|
      response = pw.context.request.get(URI.join(page.current_url, href).to_s)
      [ response.status, response.headers["content-type"].to_s.split(";").first, response.body ]
    end
  end

  def pdf_text(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join(" ").squish

  it "compose le modèle, lit l'aperçu, puis la réception imprime l'étiquette de l'intervenant selon ce modèle" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Types de visiteurs" }
    within("[data-testid='visitor-types']") { click_link "Intervenant" }
    within("[data-testid='label-template']") do
      uncheck "Entité"
      uncheck "Entreprise"
      check "Type de visiteur"
      expect(page).to have_css("[data-testid='label-fields'] li", count: 4) # nom, hôte, date, type
      3.times { |i| all("[data-testid='label-fields'] li")[3 - i].find("button[aria-label='Monter']").click } # type de visiteur en tête
      expect(first("[data-testid='label-fields'] li")).to have_text("Type de visiteur")
      status, type, body = follow(find_link("Aperçu de l'étiquette (PDF)")[:href])
      expect([ status, type ]).to eq([ 200, "application/pdf" ])
      expect(pdf_text(body)).to include("Intervenant", "Marie Exemple").and(satisfy { |t| !t.include?("Exemple SA") })
    end
    check "Imprimer l'étiquette à l'arrivée"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(with_tenant(acme) { VisitorType.find_by!(key: "contractor").label_fields }).to eq(%w[visitor_type name host date])

    within("nav.sidebar") { click_link "Sur site" }
    expect(page).to have_css("[data-testid='presence-rows']", text: "Lise Meitner")
    status, type, body = follow(find_link("Étiquette")[:href])
    expect([ status, type ]).to eq([ 200, "application/pdf" ])
    text = pdf_text(body)
    expect(text.index("Intervenant")).to be < text.index("Lise Meitner")
    expect(text).not_to include("Atome SA", "Acme SA")
  end
end
