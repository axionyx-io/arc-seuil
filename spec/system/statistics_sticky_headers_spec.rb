# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-01, STA-04 (tableau des heures d'affluence). (ordre d'Axionyx du 28/11,
# lot C ; relecture du PDF 3.16, capture 2) : au défilement, les en-têtes du tableau des heures sortaient de la vue, il
# ne restait que des chiffres sans colonne lisible. L'en-tête reste visible sous la barre du haut tant que le tableau
# est à l'écran ; l'écart « arrivées > visites » (visite de groupe) est expliqué à l'écran.
RSpec.describe "Statistiques : en-têtes collants et arrivées d'un groupe", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:host) { create(:user, name: "David Favre") }
  let(:day) { 2.days.ago.in_time_zone(site.zone).to_date }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      type = VisitorType.find_by(key: "visitor") || VisitorType.install_defaults!.first
      (6..20).each do |hour|
        at = site.zone.local(day.year, day.month, day.day, hour, 10)
        visit = create(:visit, site: site, visitor_type: type, host_user: host, scheduled_at: at, status: "left")
        # Visite de groupe : deux personnes, donc deux arrivées pour une visite.
        2.times do |i|
          visitor = create(:visitor, last_name: "Groupe#{hour}-#{i}")
          create(:visit_visitor, visit: visit, visitor: visitor)
          create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: at, left_at: at + 30.minutes, departure_origin: "desk")
        end
      end
    end
  end

  it "garde l'en-tête du tableau des heures visible au défilement et explique les arrivées d'un groupe" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Statistiques" }
    table = find("[data-testid='stats-by-hour']")
    expect(table).to have_css("tbody tr", count: 15)
    geometry = page.evaluate_script(<<~JS)
      (() => {
        const table = document.querySelector("[data-testid='stats-by-hour']");
        const th = table.querySelector("thead th");
        const bar = document.querySelector(".topbar");
        // Défile jusqu'au milieu du tableau : sa première ligne est passée sous la barre du haut.
        const rows = table.querySelectorAll("tbody tr");
        const middle = rows[8].getBoundingClientRect().top + window.scrollY;
        window.scrollTo(0, middle - bar.getBoundingClientRect().bottom - 4);
        const head = th.getBoundingClientRect();
        const hit = document.elementFromPoint(head.left + 4, head.top + head.height / 2);
        return { headTop: head.top, barBottom: bar.getBoundingClientRect().bottom, firstRowTop: rows[0].getBoundingClientRect().top,
                 visible: !!hit && th.contains(hit), text: th.textContent.trim() };
      })()
    JS
    expect(geometry["firstRowTop"]).to be < geometry["barBottom"] # le tableau a bien défilé sous la barre
    expect(geometry["headTop"]).to be >= geometry["barBottom"] - 1
    expect(geometry).to include("visible" => true, "text" => "Heure")
    expect(page).to have_css("[data-testid='stat-arrivals-legend']", text: "Une visite de groupe compte une arrivée par personne")
    expect_accessible("Statistiques, tableau des heures défilé")
  end
end
