# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11
# Audit neutre du 26/11 : « les bornes se renomment par une boîte de dialogue du navigateur » et « durée de validité du
# code non indiquée ». Le nom se modifie dans la page ; le code généré dit jusqu'à quelle heure il vaut.
RSpec.describe "Administration : renommer une borne et voir la validité de son code", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let!(:kiosk) { create(:kiosk, site: site, name: "Tablette du hall") }

  before { map_groups!(acme) }

  it "renomme la borne dans la page, sans boîte de dialogue, et montre l'heure de fin du code" do
    dialogs = []
    page.driver.with_playwright_page { |pw| pw.on("dialog", ->(dialog) { dialogs << dialog.type && dialog.dismiss }) }
    sign_in_through_ui("b.keller")
    row = find("[data-testid='kiosks'] tr[data-kiosk='Tablette du hall']")
    row.click_button("Renommer")
    row.fill_in("Nom de la tablette", with: "Tablette de l'accueil")
    row.click_button("Enregistrer le nom")
    expect(page).to have_css("[data-testid='kiosks'] tr[data-kiosk='Tablette de l\\'accueil']")
    expect(kiosk.reload.name).to eq("Tablette de l'accueil")
    expect(dialogs).to eq([])

    find("[data-testid='kiosks'] tr[data-kiosk='Tablette de l\\'accueil']").click_button("Générer un code")
    expect(page).to have_css("[data-testid='activation-code']")
    until_time = kiosk.reload.activation_expires_at.in_time_zone("Europe/Zurich").strftime("%H:%M")
    expect(page).to have_css("[data-testid='activation-code-validity']", text: until_time)
  end
end
