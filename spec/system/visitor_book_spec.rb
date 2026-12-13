# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10 (recherche par début de mot :, lot C)
RSpec.describe "Carnet d'adresses : rechercher et réutiliser en un clic (VIS-10)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "laisse un hôte, sur smartphone, retrouver une fiche de son carnet et préremplir une nouvelle visite" do
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 390, height: 844) }
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    curie = with_tenant(acme) do
      create(:visitor, owner_user: User.find_by!(login: "d.favre"), first_name: "Marie", last_name: "Curie", company: "Radium SA")
    end
    with_tenant(acme) { create(:visitor, owner_user: nil, last_name: "Curie", first_name: "Ève") } # carnet partagé : invisible
    click_link "Carnet d'adresses"
    fill_in "Nom ou entreprise", with: "radium sa"
    click_button "Rechercher"
    within("[data-testid='visitors']") { expect(page).to have_content("Marie Curie").and have_no_content("Ève") }
    find("[data-visitor='#{curie.public_id}'] [data-action='reuse']").click
    expect(page).to have_css("input[aria-label='Nom']") { |input| input.value == "Curie" } # attend le préremplissage
    fill_in "Date", with: 3.days.from_now.to_date.iso8601
    click_button "Enregistrer la visite"
    within("[data-testid='visits']") { expect(page).to have_content("Marie Curie") }
    with_tenant(acme) { expect(Visitor.where(owner_user: User.find_by!(login: "d.favre")).count).to eq(1) }
    expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to be(true)
  end

  it "laisse la réception retrouver une fiche par les 3 premières lettres d'un mot du nom" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    with_tenant(acme) do
      create(:visitor, first_name: "Marie", last_name: "Fontaine", company: "Radium SA")
      create(:visitor, first_name: "Niels", last_name: "Bohr", company: "Copenhague")
    end
    click_link "Carnet d'adresses"
    expect(page).to have_content("« Fon » trouve « Fontaine »")
    fill_in "Nom ou entreprise", with: "Fon"
    click_button "Rechercher"
    within("[data-testid='visitors']") { expect(page).to have_content("Marie Fontaine").and have_no_content("Bohr") }
  end
end
