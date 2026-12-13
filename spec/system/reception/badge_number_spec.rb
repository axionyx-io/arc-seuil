# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13 (Axionyx 02/12, décision A9), CDC de la V2 point 13 E2, E3, P5 ; REC-02, REC-04, URG-01, URG-05.
# De l'écran à l'effet, en mode « numéro » : l'accueil tape 1234 dans « Sur site » pour un visiteur arrivé ; le numéro est
# enregistré (base), visible au registre et sur la liste d'urgence, imprimé dans le PDF de la liste d'urgence (PDF
# téléchargé par la page et lu) ; au départ enregistré par l'accueil, « Badge n° 1234 à récupérer » s'affiche. Aucun
# écran Exos (pas de bouton « Émettre un badge ») et aucun BadgeSyncJob.
RSpec.describe "Réception : numéro de badge saisi (V2-13)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:check_in) do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner", company: "Fission GmbH")
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago)
    end
  end

  before { map_groups!(acme) }

  # PDF téléchargé par la page elle-même (session du navigateur), rendu en Base64 pour être lu ici.
  def browser_pdf(path)
    data = page.evaluate_async_script(<<~JS, path)
      const done = arguments[arguments.length - 1];
      fetch(arguments[0], { credentials: "same-origin" }).then((r) => r.arrayBuffer()).then((buf) => {
        let s = ""; new Uint8Array(buf).forEach((b) => (s += String.fromCharCode(b))); done(btoa(s));
      });
    JS
    PDF::Reader.new(StringIO.new(Base64.decode64(data))).pages.map(&:text).join(" ")
  end

  it "l'accueil tape 1234 : registre, liste d'urgence, PDF lu, puis rappel au départ, sans Exos", :aggregate_failures do
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Sur site" }
    row = find("[data-testid='presence-rows'] tr", text: "Lise Meitner")
    expect(row).to have_no_css("[data-action='badge']") # aucun écran Exos en mode « numéro »
    within(row) do
      find("[data-testid='badge-number-input']").fill_in(with: "1234")
      find("[data-action='badge-number-save']").click
    end
    # Confirmation AU-DESSUS du tableau, jamais dans la cellule.
    expect(page).to have_css("[data-testid='presence-badge-status'] [role='status']", text: "Badge n° 1234 enregistré pour Lise Meitner.")
    expect(with_tenant(acme) { check_in.reload.badge_number }).to eq("1234")
    expect(page).to have_css("[data-testid='badge-number'][data-number='1234']")

    within("nav.sidebar") { click_link "Registre" }
    expect(page).to have_css("[data-testid='registry-badge-number']", text: "Badge n° 1234")

    within("nav.sidebar") { click_link "Urgence" }
    expect(page).to have_css("[data-testid='emergency-badge-number']", text: "Badge n° 1234")
    expect(browser_pdf("/app/emergency.pdf?site=#{site.public_id}")).to include("Badge n°", "Lise Meitner", "1234")

    within("nav.sidebar") { click_link "Sur site" }
    accept_confirm { find("[data-testid='presence-rows'] tr", text: "Lise Meitner").find("[data-action='depart']").click }
    expect(page).to have_css("[role='status']", text: "Badge n° 1234 à récupérer.")
    expect(with_tenant(acme) { check_in.reload.left_at }).to be_present
    expect(SolidQueue::Job.where(class_name: "BadgeSyncJob").count).to eq(0)
  end
end
