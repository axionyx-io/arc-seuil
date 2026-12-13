# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-01, STA-02, STA-03 — l'administrateur ouvre le tableau de bord, change de période et voit
# tuiles, barres et tableaux.
RSpec.describe "Administration : statistiques (STA-01 à 03)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      host = create(:user, name: "David Favre")
      [ 1, 1, 3, 5 ].each do |days|
        visit = create(:visit, site: hall, visitor_type: type, host_user: host, scheduled_at: days.days.ago, status: "left", created_by: host)
        create(:check_in, visit: visit, site: hall, arrived_at: days.days.ago)
      end
    end
  end

  it "affiche les tuiles, les barres par jour et les ventilations" do
    sign_in_through_ui("b.keller")
    click_link "Statistiques"
    expect(page).to have_css("[data-testid='stat-tiles']", text: "4")
    click_button "7 jours"
    expect(page).to have_css("[data-testid='chart-by-day'] .chart__bar", count: 7)
    expect(page).to have_css("[data-testid='stats-by_host']", text: "David Favre")
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/statistiques.png").to_s) }
  end
end
