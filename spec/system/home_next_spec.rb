# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-01 (registre). Revue du 12/11 (T6) : à 20 h, l'accueil listait encore en « Prochaines
# arrivées » une visite de 14 h. Seules les visites dont la plage (heure prévue + durée) n'est pas finie y figurent ; la
# visite dépassée reste « attendue » au registre jusqu'à la fin de la journée.
RSpec.describe "Accueil : prochaines arrivées", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "ne montre plus une arrivée dont la plage est dépassée, mais la garde au registre" do
    with_tenant(acme) do
      site.site_tenant_for(acme).update_settings!(default_site: true)
      { "Aline Aubert" => 3.hours.ago, "Bastien Barras" => 2.hours.from_now }.each do |name, at|
        visit = create(:visit, site: site, scheduled_at: at, duration_min: 60, status: "expected")
        first, last = name.split
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: first, last_name: last), status: "expected")
      end
    end
    sign_in_through_ui("a.martin")
    within("[data-testid='home-next']") do
      expect(page).to have_content("Bastien Barras")
      expect(page).to have_no_content("Aline Aubert")
    end
    visit "/app#/registry"
    expect(page).to have_content("Aline Aubert")
  end
end
