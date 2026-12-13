# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-02, DISP-02, §7.5. (ordre d'Axionyx du 28/11, lot C) : « Sur site »
# dont la relecture échoue (réseau coupé : requêtes interrompues par le navigateur) garde la dernière liste, marquée
# « Liste de HH:MM, pas à jour » (heure du site), atténuée, sans violation axe ; elle redevient normale au retour du réseau.
RSpec.describe "Sur site : liste gardée marquée périmée quand la relecture échoue (REC-02)", :realtime, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def arrival!(name)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: VisitorType.install_defaults!.last, scheduled_at: Time.current)
      participation = create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: name))
      ArrivalRecorder.after_arrival!(ArrivalRecorder.announced!(participation, site: site, origin: "desk"))
    end
  end

  it "dit de quand date la liste gardée, puis l'oublie au retour du réseau" do
    arrival!("Gardée")
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Sur site" }
    expect(page).to have_css("[data-testid='presence-rows']", text: "Marie Gardée")
    read_at = Time.current.in_time_zone(site.time_zone)
    abort = ->(route, _request) { route.abort }
    page.driver.with_playwright_page { |pw| pw.route("**/app/presence?*", abort) }
    arrival!("Suivante") # signal « changed » (WebSocket) ou interrogation de repli (5 s) : la relecture part et échoue
    expect(page).to have_css("[data-testid='load-failed']", wait: 12)
    notice = find("[data-testid='stale-notice']")
    expect([ read_at, read_at - 60 ].map { |t| "Liste de #{t.strftime('%H:%M')}, pas à jour" }).to include(notice.text[/Liste de \d\d:\d\d, pas à jour/])
    expect(page).to have_css(".live-stale[aria-describedby='presence-stale'] [data-testid='presence-rows']", text: "Marie Gardée")
    expect(page).to have_css("[data-testid='presence-count'][data-live='false']", text: "pas à jour") # jamais « en direct »
    expect(page).to have_css("[data-testid='load-failed']", text: "Réponse non reçue Vérifiez")
    page.save_screenshot(Rails.root.join("tmp/recette/captures/sur_site_liste_perimee.png").to_s)
    expect_accessible("/presence (liste périmée)")
    page.driver.with_playwright_page { |pw| pw.unroute("**/app/presence?*") }
    click_button "Réessayer"
    expect(page).to have_no_css("[data-testid='stale-notice']", wait: 10)
    expect(page).to have_no_css(".live-stale")
  end
end
