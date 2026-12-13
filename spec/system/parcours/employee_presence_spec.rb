# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-02 (présence des employés, pour compléter la liste d'urgence), V2-1 (Axionyx 02/12 : « enlever
# la notion de je suis employé pointé » ; décisions Q1, E1, M4 d'Axionyx), de l'écran à l'effet : l'administrateur active
# le pointage pour l'ENTITÉ (coupé par défaut) puis sur le site ; l'employé pointe son arrivée depuis « Ma présence »
# (jamais à la tablette, plus de QR personnel) ; la sécurité le voit sur la liste d'urgence comme employé ; l'employé pointe
# son départ et quitte la liste. La tablette n'a aucun bouton employé.
RSpec.describe "Présence des employés depuis « Ma présence » (OPT-02, V2-1)", :roles, type: :system do
  include KioskHelpers

  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "active la présence, pointe depuis le profil, montre l'employé sur la liste d'urgence puis pointe son départ" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/tenant"
    check "Pointage des employés (« Ma présence ») : les collaborateurs pointent leur présence depuis le back-office ; jamais au kiosque"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    click_link "Sites"
    click_link "Acme — siège"
    check "Présence des employés : pointage depuis « Ma présence » du back-office, visible sur la liste d'urgence (donnée RH ; à activer aussi pour l'entité)"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")

    Capybara.using_session(:kiosk) do
      activate_kiosk(create(:kiosk, site: site))
      expect(page).to have_css("[data-testid='action-choice']")
      expect(page).to have_no_css("[data-action='employee']") # jamais de pointage à la tablette
    end

    Capybara.using_session(:employee) do
      sign_in_through_ui("d.favre")
      expect(page).to have_css("[data-testid='signed-in']")
      visit "/app#/preferences"
      within("[data-testid='employee-presence']") do
        expect(page).to have_no_css("[data-testid='employee-qr']") # plus de QR personnel (M4)
        click_button "Pointer mon arrivée"
      end
      expect(page).to have_css("[data-testid='employee-presence']", text: "présent·e")
    end

    visit "/app#/emergency"
    expect(page).to have_css("tr", text: "David Favre")
    expect(page).to have_css("tr", text: "Employé·e")

    Capybara.using_session(:employee) do
      visit "/app?ecran=2#/preferences"
      within("[data-testid='employee-presence']") { click_button "Pointer mon départ" }
      expect(page).to have_css("[data-testid='employee-presence']", text: "absent·e")
    end
    visit "/app?ecran=2#/emergency" # chargement complet : la liste est relue
    expect(page).to have_no_css("tr", text: "David Favre")
  end
end
