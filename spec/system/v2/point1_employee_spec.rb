# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-01, URG-03, OPT-02 (contredite), V2-1 (Axionyx 02/12, vocal 42 : « enlever la notion de je suis
# employé pointé ») ; décisions Q1, E1 et M4 d'Axionyx.
# - Kiosque (iPad paysage 1024×768 et portrait 820×1180, au doigt) : aucun bouton « employé » à l'accueil, même avec
#   l'ancien réglage activé en base pour l'entité ET le site.
# - Back-office : « Ma présence » n'apparaît pas tant que le paramètre d'entité est coupé ; activé, elle ne montre plus
#   aucun QR personnel. Un employé déclaré sur le site depuis l'écran « Employés déclarés » figure sur la liste d'urgence.
RSpec.describe "V2-1 : pointage employé retiré, employés déclarés sur la liste d'urgence", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  { ipad_landscape: "1024", ipad_portrait: "820" }.each do |driver, width|
    it "accueil du kiosque sans bouton employé, même avec l'ancien réglage activé (#{width} px)" do
      driven_by driver
      acme.update!(employee_presence_enabled: true)
      site.site_tenant_for(acme).update_settings!("employee_presence" => true)
      activate_kiosk(create(:kiosk, site: site))
      expect(page).to have_css("[data-testid='action-choice']")
      expect(page).to have_button("J'ai un rendez-vous")
      expect(page).to have_no_css("[data-action='employee']")
      expect(page).to have_no_text(/employé/i)
      page.save_screenshot(Rails.root.join("tmp/recette/captures/v2-point1-accueil-#{width}.png").to_s)
    end
  end

  it "« Ma présence » cachée tant que le paramètre d'entité est coupé, sans QR une fois activé" do
    site.site_tenant_for(acme).update_settings!("employee_presence" => true)
    sign_in_through_ui("d.favre")
    visit "/app#/preferences"
    expect(page).to have_css("h1", text: "Mes notifications")
    expect(page).to have_no_css("[data-testid='employee-presence']")
    acme.update!(employee_presence_enabled: true)
    page.refresh
    expect(page).to have_css("[data-testid='employee-presence']", text: "Acme — siège")
    expect(page).to have_no_css("[data-testid='employee-qr']")
    expect(page).to have_no_text("QR")
  end

  it "déclare un employé sur le site depuis l'écran « Employés déclarés », puis le lit sur la liste d'urgence" do
    site
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Employés déclarés" }
    expect(page).to have_css("[data-testid='site-staff']")
    fill_in "Nom complet", with: "Anne Martin"
    fill_in "Service", with: "Logistique"
    click_button "Déclarer"
    expect(page).to have_css("[data-testid='site-staff-rows'] tr", text: "Anne Martin")
    expect_accessible("employés déclarés")
    within("nav.sidebar") { click_link "Urgence" }
    expect(page).to have_css("tr", text: "Anne Martin")
    expect(page).to have_css("tr", text: "Logistique")
  end
end
