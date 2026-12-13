# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-04 : sur un accueil commun, l'administrateur d'Acme active le partage de la liste de
# surveillance (Globex l'a activé de son côté) ; un visiteur inscrit sur la liste de Globex arrive au kiosque pour Acme ;
# la sécurité d'Acme voit la correspondance avec « la liste partagée de Globex SA », sans l'entrée ni son motif.
RSpec.describe "Liste de surveillance partagée (SEC-04)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    with_tenant(globex) { create(:watchlist_entry, first_name: "Ivan", last_name: "Kessler", company: nil, kind: "banned", reason: "Motif Globex") }
    hall.site_tenant_for(globex).update_settings!(shared_watchlist: true) # accord de Globex
  end

  it "active le partage à l'écran du site, puis la sécurité d'Acme voit la correspondance avec la liste de Globex" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/sites/#{hall.public_id}"
    check "shared_watchlist"
    click_button "Enregistrer"
    expect(page).to have_css(".flash--notice")
    expect(hall.site_tenant_for(acme).reload.site_settings.shared_watchlist).to be(true)

    Capybara.reset_session!
    activate_kiosk(create(:kiosk, site: hall))
    click_button "Acme SA"
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Ivan"
    fill_in "Nom", with: "Kessler"
    click_button "Continuer"
    fill_in "host-query", with: "Kel"
    click_button "Beat Keller"
    expect(page).to have_css("[data-testid='summary']")

    Capybara.reset_session!
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Liste de surveillance" }
    alert = find("[data-alert-state='open']", text: "Ivan Kessler")
    expect(alert).to have_text("la liste partagée par Globex SA")
    expect(page).to have_no_content("Motif Globex")
  end
end
