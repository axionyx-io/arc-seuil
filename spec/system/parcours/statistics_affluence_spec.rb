# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-04 (heures d'affluence et durée moyenne à l'écran : tuiles, barres par heure du site,
# tableau des heures), STA-05 (heures des intervenants par entreprise à l'écran, export CSV SUIVI : téléchargé avec la
# session du navigateur et lu, sans nom de personne).
RSpec.describe "Parcours : affluence, durée moyenne et heures des intervenants (STA-04, STA-05)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      types = VisitorType.install_defaults!.index_by(&:key)
      host = create(:user, name: "David Favre")
      day = 2.days.ago.in_time_zone(hq.zone).to_date
      [ [ 9, 45, "visitor", nil ], [ 14, 120, "contractor", "Atome SA" ], [ 14, 75, "contractor", "Atome SA" ] ].each do |hour, minutes, key, company|
        arrived = hq.zone.local(day.year, day.month, day.day, hour, 10)
        visitor = create(:visitor, last_name: "Meitner", company: company)
        visit = create(:visit, site: hq, visitor_type: types.fetch(key), host_user: host, scheduled_at: arrived, status: "left")
        create(:visit_visitor, visit: visit, visitor: visitor)
        create(:check_in, visit: visit, visitor: visitor, site: hq, arrived_at: arrived, left_at: arrived + minutes.minutes)
      end
    end
  end

  def follow(href)
    page.driver.with_playwright_page do |pw|
      response = pw.context.request.get(URI.join(page.current_url, href).to_s)
      [ response.status, response.headers["content-type"].to_s.split(";").first, response.body ]
    end
  end

  it "montre l'heure de pointe, la durée moyenne et les heures par entreprise, puis exporte ces heures en CSV" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Statistiques" }
    click_button "7 jours"
    expect(page).to have_css("[data-testid='stat-peak-hour']", text: "14 h \u2060–\u2060 15 h") # insécable : espaces insécables et gluons autour du tiret
    expect(page).to have_css("[data-testid='stat-average-stay']", text: "1 h 20 min") # (45 + 120 + 75) / 3
    expect(page).to have_css("[data-testid='chart-by-hour'] .chart__bar", count: 24)
    expect(all("[data-testid='stats-by-hour'] tbody tr").map { |row| row.all("td").map(&:text) })
      .to eq([ [ "9 h \u2060–\u2060 10 h", "1" ], [ "14 h \u2060–\u2060 15 h", "2" ] ])
    row = find("[data-testid='stats-contractors'] tbody tr")
    expect(row.all("td").map(&:text)).to eq([ "Atome SA", "2", "2", "1", "3,3", "0" ])

    status, type, body = follow(find_link("Exporter les heures en CSV")[:href])
    expect([ status, type ]).to eq([ 200, "text/csv" ])
    lines = body.force_encoding("UTF-8").delete_prefix(SafeCsv::BOM).lines.map(&:chomp).reject(&:empty?)
    expect(lines.drop(1).map { |line| line.split(";").values_at(0, 2, 4) }).to eq([ [ "Atome SA", "2", "3,3" ] ]) # décimale française
    expect(body).not_to include("Meitner")
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/statistiques-affluence.png").to_s, fullPage: true) }
  end
end
