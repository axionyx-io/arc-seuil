# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 E1 (enregistrer n'est pas publier, l'écran le dit toujours) et V2-17 F ; démo V2 du 07/12 :
# juste après la bascule, la n°1 fige l'accueil d'avant le Studio (part apparence
# « as_before ») et le brouillon n'a jamais été enregistré ; le Studio dit « brouillon proposé non encore publié »,
# jamais « Brouillon modifié » sans geste humain. Enregistrer → « modifié » ; Publier → « identique ».
RSpec.describe "Studio : état du brouillon après la bascule (V2-18, démo V2 07/12)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:initial) { "Version n°1 : accueil d'avant le Studio ; brouillon proposé non encore publié" }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    KioskPublication.publish_initial!(site_tenant) # la bascule : n°1 figée depuis ce que la tablette sert
  end

  def open_studio
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    # Assemblage V2 : le Studio s'ouvre sur « Parcours » (E6, premier de TAB_ORDER) ; l'onglet Apparence se choisit.
    within("nav.studio-tabs") { click_button "Apparence" }
    expect(page).to have_css("[data-testid='appearance-tab']")
  end

  it "bascule → « proposé non encore publié » ; Enregistrer → « modifié » ; Publier → « identique »" do
    open_studio
    expect(page).to have_css("[data-testid='draft-status']", text: initial)
    expect(page).to have_no_css(".studio-draft-status--changed")
    expect(page).to have_css("[data-testid='open-publish']:not([disabled])") # le brouillon proposé se publie

    find("[data-testid='template-landscape-stack']").click
    click_button "Enregistrer"
    expect(page).to have_content("Brouillon enregistré")
    expect(page).to have_css("[data-testid='draft-status']", text: "Brouillon modifié — non publié")
    expect(page).to have_css(".studio-draft-status--changed")

    find("[data-testid='open-publish']").click
    within("dialog[open]") do
      choose "Maintenant"
      click_button "Publier maintenant"
    end
    expect(page).to have_css("[data-testid='draft-status']", text: "Brouillon identique à la version publiée n°2")
  end
end
