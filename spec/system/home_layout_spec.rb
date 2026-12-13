# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-09 (accueil de l'hôte), §7.5. (ordre d'Axionyx du 28/11, lot C) : à
# l'accueil de l'hôte, la date d'une visite tenait sur 3 lignes (« 28 nov. / 2026, / 10:00 ») alors que la largeur était
# libre, et le message « Bienvenue, … » chevauchait le haut de la carte « Premiers pas ». La date tient sur une ligne
# (1440 et 1024 px ; au téléphone, elle passe au-dessus du nom), et le message est posé dans la page, sans rien couvrir.
RSpec.describe "Accueil de l'hôte : dates sur une ligne, message sans chevauchement (VIS-09)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def measure_script = <<~JS
    (() => {
      const rect = (e) => e.getBoundingClientRect();
      const times = Array.from(document.querySelectorAll("[data-testid='home-my-visits'] .next-time")).map((e) => {
        const lh = parseFloat(getComputedStyle(e).lineHeight) || 24;
        return Math.round(rect(e).height / lh);
      });
      const flash = document.querySelector(".flash[role='status']");
      const f = flash && rect(flash);
      const overlaps = f ? Array.from(document.querySelectorAll("main .panel")).filter((p) => {
        const r = rect(p);
        return !(r.bottom <= f.top || r.top >= f.bottom || r.right <= f.left || r.left >= f.right) && !p.contains(flash);
      }).map((p) => p.dataset.testid || p.className) : null;
      return { times, flash: flash ? flash.textContent.trim() : null, overlaps,
               page: document.documentElement.scrollWidth, view: window.innerWidth };
    })()
  JS

  it "écrit la date d'une visite sur une ligne et pose « Bienvenue » sans couvrir de carte" do
    favre = create(:user, login: "d.favre", name: "David Favre")
    with_tenant(acme) do
      upcoming = create(:visit, site: site, host_user: favre, scheduled_at: 3.days.from_now.change(hour: 10), purpose: "Audit")
      create(:visit_visitor, visit: upcoming, visitor: create(:visitor, first_name: "Aline", last_name: "Aubert"))
    end
    [ [ 1440, 900 ], [ 1024, 768 ], [ 390, 844 ] ].each do |width, height|
      Capybara.reset_sessions!
      page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: width, height: height) }
      sign_in_through_ui("d.favre")
      expect(page).to have_css("[data-testid='home-my-visits'] .next-time")
      m = page.evaluate_script(measure_script)
      expect(m["times"]).to eq([ 1 ]), "#{width} px : date sur #{m['times']} lignes"
      expect(m["flash"]).to include("Bienvenue"), "#{width} px"
      expect(m["overlaps"]).to eq([]), "#{width} px : le message couvre #{m['overlaps']}"
      expect(m["page"]).to be <= m["view"], "#{width} px : débordement"
      page.save_screenshot(Rails.root.join("tmp/recette/captures/accueil_hote_#{width}.png").to_s)
    end
  end
end
