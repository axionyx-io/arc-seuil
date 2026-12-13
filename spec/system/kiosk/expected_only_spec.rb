# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-13 : l'administrateur active « visiteurs attendus uniquement » pour son entité sur le site ;
# la tablette ne propose plus l'enregistrement sans rendez-vous et renvoie vers l'accueil ; l'arrivée pré-annoncée reste.
RSpec.describe "Kiosque en mode « visiteurs attendus uniquement » (KIO-13)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "active le mode dans l'administration du site, puis la tablette renvoie les visiteurs sans rendez-vous vers l'accueil" do
    sign_in_through_ui("b.keller")
    click_link "Sites"
    click_link "Acme — siège"
    check "Visiteurs attendus uniquement : le kiosque renvoie les visiteurs sans rendez-vous vers l'accueil"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(site.site_tenant_for(acme).reload.site_settings.expected_only).to be(true)

    code = create(:kiosk, site: site).issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"
    expect(page).to have_button("J'ai un rendez-vous")
    expect(page).to have_no_button("Je n'ai pas de rendez-vous")
    expect(page).to have_css("[data-testid='expected-only']", text: "Sans rendez-vous ? Adressez-vous à l'accueil.")
  end
end
