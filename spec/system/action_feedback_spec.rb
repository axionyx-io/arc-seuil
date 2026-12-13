# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11 (code d'activation des bornes), VIS-08 (renvoyer l'invitation), REC-05 (badge à la
# demande), §7.5. (ordre d'Axionyx du 28/11, lot C) : « Générer un code », « Renvoyer l'invitation » et
# « Émettre un badge » ne confirmaient rien à l'endroit du clic (le robot « zéro plantage » les comptait « action
# muette »). Chaque action dit son succès À CÔTÉ DU BOUTON (role="status") et son échec au même endroit (role="alert").
RSpec.describe "Actions du back-office : retour visible à l'endroit du clic (§7.5)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def cut_network(pattern)
    page.driver.with_playwright_page { |pw| pw.route(pattern, ->(route, _request) { route.abort }) }
  end

  it "« Générer un code » : succès puis échec, dans la ligne de la borne" do
    create(:kiosk, site: site, name: "Tablette du hall")
    sign_in_through_ui("b.keller")
    row = find("[data-testid='kiosks'] tr", text: "Tablette du hall")
    within(row) do
      click_button "Générer un code"
      expect(page).to have_css("[data-testid='action-feedback'][role='status']", text: "Nouveau code généré")
      expect(page).to have_css("[data-testid='activation-code']")
    end
    cut_network("**/activation_code")
    within(row) do
      click_button "Générer un code"
      expect(page).to have_css("[data-testid='action-feedback-error'][role='alert']", text: "La réponse du serveur n'est pas arrivée")
    end
  end

  it "« Renvoyer l'invitation » : le message est à côté du bouton" do
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    record = with_tenant(acme) do
      create(:visit, site: site, visitor_type: VisitorType.install_defaults!.first, host_user: User.find_by!(login: "d.favre"),
                     scheduled_at: 3.days.from_now).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      end
    end
    visit "/app#/visits/#{record.public_id}"
    button = find("[data-action='resend']")
    button.click
    feedback = button.find(:xpath, "..").find("[data-testid='action-feedback']", text: "Invitation renvoyée (visiteurs : 1).")
    expect(feedback[:role]).to eq("status")
  end

  it "« Émettre un badge » : le message est dans la ligne du visiteur" do
    with_tenant(acme) do
      visit = create(:visit, site: site, host_user: create(:user, login: "x.hote", name: "Xavier Hôte"), scheduled_at: Time.current)
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: Time.current)
    end
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, default_access_profile: "batiment").to_h)
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Sur site" }
    row = find("[data-testid='presence-rows'] tr", text: "Marie Curie")
    within(row) do
      click_button "Émettre un badge"
      expect(page).to have_css("[data-testid='action-feedback'][role='status']", text: "Badge demandé pour Marie Curie")
    end
  end
end
