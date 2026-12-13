# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-07, KIO-09. Audit neutre du 26/11 (ergonomie) : le départ était enregistré dès le toucher
# d'un résultat masqué, sans confirmation ; la recherche passe désormais par « Confirmer mon départ » / « Ce n'est pas
# moi ». Le QR de sortie, personnel, reste sans confirmation. V2-3 et V2-4 : la recherche par nom est
# remplacée par l'e-mail exact, et la confirmation salue la personne (« Au revoir Madame Curie ») ; V2-5 : l'au revoir
# reste jusqu'à « Terminer » (ou 5 min sans geste).
RSpec.describe "Kiosque : départ par QR de sortie ou e-mail (KIO-07, V2-3)", type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:check_in) do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example", salutation: "ms")
      visit = create(:visit, site: site, status: "arrived")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site)
    end
  end

  it "enregistre le départ par le QR de sortie, salue, et revient à l'accueil par « Terminer »" do
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je quitte le bâtiment"
    present_qr(with_tenant(acme) { QrToken.departure(check_in) })
    expect(page).to have_css("[data-testid='goodbye']", text: "Au revoir Madame Curie")
    expect(with_tenant(acme) { check_in.reload.left_at }).to be_present
    click_button "Terminer"
    expect(page).to have_css("[data-testid='action-choice']")
  end

  # Décision de 22h00 : « Marie C. ? » seulement avant la confirmation ; « Au revoir Madame Curie » à l'au revoir.
  it "trouve la personne par son e-mail exact, la salue, et ne part qu'à la confirmation" do
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je quitte le bâtiment"
    identify_by_email("Marie@Radium.example", field: "departure-email")
    expect(page).to have_css("[data-testid='departure-confirm']", text: "Marie C. ?")
    expect(page).to have_no_content("Radium").and have_no_content("Curie")
    expect(with_tenant(acme) { check_in.reload.left_at }).to be_nil # rien d'enregistré avant la confirmation
    click_button "Ce n'est pas moi"
    expect(page).to have_css("[data-testid='action-choice']")
    expect(with_tenant(acme) { check_in.reload.left_at }).to be_nil
    click_button "Je quitte le bâtiment"
    identify_by_email("marie@radium.example", field: "departure-email")
    click_button "Confirmer mon départ"
    expect(page).to have_css("[data-testid='goodbye']", text: "Au revoir Madame Curie")
    expect(with_tenant(acme) { check_in.visit.reload.status }).to eq("left")
  end
end
