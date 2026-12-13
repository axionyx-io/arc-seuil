# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : accueil, entité et type de visiteur (KIO-01, KIO-02, ADM-04)", type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    with_tenant(acme) { VisitorType.install_defaults! }
    with_tenant(globex) { create(:visitor_type, key: "livraison", name_i18n: { "fr" => "Livraison", "de" => "Lieferung" }) }
  end

  it "propose les entités du hall, puis les types de l'entité choisie, en FR puis en DE" do
    code = create(:kiosk, site: hall).issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"

    within("[data-testid='kiosk-screen']") { expect(page).to have_button("Acme SA").and have_button("Globex SA") }
    click_button "Acme SA"
    expect(page).to have_css("[data-testid='action-choice']")
    expect(page).to have_button("Je n'ai pas de rendez-vous", disabled: :all)
    click_button "Deutsch"
    expect(page).to have_content("Was möchten Sie tun?")
    find("[data-testid='back']").click
    click_button "Globex SA"
    expect(page).to have_css("[data-testid='tenant-name']", text: "Globex SA")
    expect(page).to have_no_button("Acme SA")
  end
end
