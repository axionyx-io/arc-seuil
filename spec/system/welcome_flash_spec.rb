# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : §7.5-f
# Audit neutre du 26/11 : « Le message « Bienvenue, … » reste affiché pendant toute la navigation (8 minutes, 10 écrans) ».
# Le message du serveur s'efface au premier changement d'écran (et après quelques secondes).
RSpec.describe "Back-office : message d'accueil après la connexion", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, tenants: [ acme ])
    map_groups!(acme)
  end

  it "montre « Bienvenue » après la connexion, puis plus au premier changement d'écran" do
    sign_in_through_ui("b.keller")
    expect(page).to have_css("main > .flash", text: "Bienvenue") # dans la page, sans rien couvrir
    within("nav.sidebar") { click_link "Visites" }
    expect(page).to have_no_css(".flash", text: "Bienvenue")
  end
end
