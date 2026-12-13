# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-01 (visites par type de visiteur et par site), STA-03 (périodes 30 jours, 6 mois et
# personnalisée ; export CSV SUIVI : téléchargé avec la session du navigateur et lu). Jeu dont chaque période a un compte
# connu d'avance : visites il y a 2 jours (siège, visiteur), 10 jours (annexe, intervenant), 100 jours (siège,
# intervenant) et 300 jours (annexe, visiteur).
RSpec.describe "Parcours : statistiques par type et par site, périodes et export (STA-01, STA-03)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:annex) { create(:site, name: "Acme — annexe", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      types = VisitorType.install_defaults!.index_by(&:key)
      host = create(:user, name: "David Favre")
      [ [ 2, hq, "visitor" ], [ 10, annex, "contractor" ], [ 100, hq, "contractor" ], [ 300, annex, "visitor" ] ].each do |days, site, key|
        visit = create(:visit, site: site, visitor_type: types.fetch(key), host_user: host, scheduled_at: days.days.ago, status: "left", created_by: host)
        create(:check_in, visit: visit, site: site, arrived_at: days.days.ago)
      end
    end
  end

  # [nom, visites] de chaque ligne d'une ventilation affichée.
  def breakdown(part)
    all("[data-testid='stats-#{part}'] tbody tr").map { |row| row.all("td").first(2).map(&:text) }.sort
  end

  # Attend la tuile « Visites » à la valeur donnée (les données arrivent après le clic).
  def expect_visits(count)
    expect(page).to have_css("[data-testid='stat-tiles'] .tile", text: /\A#{count}\s*Visites\z/)
  end

  def follow(href)
    page.driver.with_playwright_page do |pw|
      response = pw.context.request.get(URI.join(page.current_url, href).to_s)
      [ response.status, response.headers["content-type"].to_s.split(";").first, response.body ]
    end
  end

  it "ventile les visites par type de visiteur et par site, et filtre sur un site" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Statistiques" }
    click_button "6 mois"
    expect(page).to have_css("[aria-pressed='true']", text: "6 mois")
    expect_visits(3)
    expect(breakdown(:by_type)).to eq([ [ "Intervenant", "2" ], [ "Visiteur", "1" ] ])
    expect(breakdown(:by_site)).to eq([ [ "Acme — annexe", "1" ], [ "Acme — siège", "2" ] ])
    select "Acme — annexe", from: "site" # attribut name du filtre (« Site de l'export », STA-06, a le même libellé de tête)
    expect(page).to have_css("[data-testid='stats-by_site'] tbody tr", count: 1)
    expect_visits(1)
    expect(breakdown(:by_type)).to eq([ [ "Intervenant", "1" ] ])
  end

  it "change de période : 30 jours par défaut, 6 mois, puis une période choisie, et exporte la période en CSV" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Statistiques" }
    expect(page).to have_css("[aria-pressed='true']", text: "30 jours") # période par défaut
    expect_visits(2)
    click_button "6 mois"
    expect(page).to have_css("[aria-pressed='true']", text: "6 mois")
    expect_visits(3)

    fill_in "Du", with: (Date.current - 305).iso8601
    fill_in "Au", with: (Date.current - 295).iso8601
    click_button "Filtrer"
    expect(page).to have_no_css("[aria-pressed='true']") # aucune période prédéfinie : la période choisie
    expect_visits(1)
    expect(breakdown(:by_site)).to eq([ [ "Acme — annexe", "1" ] ])

    status, type, body = follow(find_link("Exporter en CSV")[:href])
    expect([ status, type ]).to eq([ 200, "text/csv" ])
    lines = body.force_encoding("UTF-8").delete_prefix("\uFEFF").lines.map(&:chomp).reject(&:empty?)
    data = lines.drop(1).map { |line| line.split(/[;,]/).first(3) }
    expect(data).to eq([ [ 300.days.ago.in_time_zone("Europe/Zurich").to_date.iso8601, "Acme — annexe", "Visiteur" ] ])
  end
end
