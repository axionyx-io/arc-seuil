# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : activation puis écran d'accueil Vue (KIO-01, KIO-02, ADM-11)", type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall, name: "Tablette hall") }

  it "s'active par code, propose les entités de l'accueil partagé et change de langue" do
    code = kiosk.issue_activation_code!
    visit "/kiosk"
    expect(page).to have_content("Activer cette tablette")
    fill_in "code", with: code
    click_button "Activer"

    expect(page).to have_css("[data-testid='entity-choice']")
    expect(page).to have_button("Acme SA").and have_button("Globex SA")
    click_button "Acme SA"
    expect(page).to have_css("[data-testid='tenant-name']", text: "Acme SA")
    expect(page).to have_content("Que souhaitez-vous faire ?")

    click_button "Deutsch"
    expect(page).to have_content("Was möchten Sie tun?")
    click_button "English"
    expect(page).to have_content("What would you like to do?")
    expect(page).to have_no_link(href: %r{/app})
  end
end
