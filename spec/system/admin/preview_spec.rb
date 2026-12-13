# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : aperçu du parcours au kiosque (ADM-08)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    hall = create(:site, name: "Hall commun", tenants: [ acme, globex ])
    hall.site_tenant_for(acme).update_settings!(texts: { "welcome" => { "fr" => "Bienvenue chez Acme" } })
  end

  it "ouvre le kiosque en aperçu pour l'entité seule, sans tablette ni écriture" do
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    click_link "Visiteur"
    select "Hall commun", from: "Site de l'aperçu"
    preview = window_opened_by { click_button "Prévisualiser au kiosque" }
    within_window(preview) do
      expect(page).to have_css("[data-testid='preview-banner']", text: "aucune visite n'est créée")
      expect(page).to have_css("[data-testid='welcome']", text: "Bienvenue chez Acme")
      expect(page).to have_no_content("Globex SA")
    end
    expect([ Kiosk.count, CheckIn.unscoped.count ]).to eq([ 0, 0 ])
  end
end
