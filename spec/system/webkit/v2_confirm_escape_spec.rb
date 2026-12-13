# frozen_string_literal: true

require "rails_helper"

# Passe Safari (WebKit) — décision d'Axionyx de 23h37 : tout écran ou panneau de CONFIRMATION ajouté ou changé par le lot A
# ne valide jamais rien sur « Échap ». Écrans couverts (iPad WebKit, clavier relié) :
# - « Est-ce bien vous ? » d'un rendez-vous par e-mail (V2-3, décision 22h00) ;
# - « Qui êtes-vous ? » d'une adresse partagée (décision 22h00, (3)) ;
# - « Est-ce bien vous ? » de « Je suis déjà venu·e » (V2-2) ;
# - confirmation du départ par e-mail (« Confirmer mon départ », V2-3) ;
# - back-office, « Retirer » un employé déclaré (V2-1 : confirmation du navigateur refusée) ;
# - back-office, modification EN LIGNE d'un employé déclaré (décision d'Axionyx du 03/12, 02h46 : Échap annule).
# Échap n'enregistre ni arrivée, ni départ, ni retrait ; l'écran reste (ou revient sans rien écrire).
# Exigences couvertes : KIO-03, KIO-07, URG-01, V2-1, V2-2, V2-3.
RSpec.describe "Passe Safari (WebKit) : Échap ne valide aucune confirmation du lot A", :midday, :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def escape
    with_page { |pw| pw.keyboard.press("Escape") }
    sleep 0.5
  end

  def invite(first, last, email)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: first, last_name: last, email: email)
      create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: 1.hour.from_now), visitor: visitor)
    end
  end

  def email!(field, email)
    fill_in field, with: email
    click_button "Valider"
  end

  it "rendez-vous, adresse partagée, déjà venu·e et départ : Échap ne valide rien" do
    driven_by :ipad_webkit_landscape
    invite("Marie", "Curie", "marie@radium.example")
    invite("Paul", "Langevin", "labo@radium.example")
    invite("Irène", "Langevin", "labo@radium.example")
    with_tenant(acme) do # Jean Specimen, déjà venu
      visitor = create(:visitor, first_name: "Jean", last_name: "Specimen", email: "jean@exemple.ch")
      visit = create(:visit, site: site, scheduled_at: 3.days.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "left")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
    end
    present = with_tenant(acme) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner", email: "lise@exemple.ch")
      visit = create(:visit, site: site, status: "arrived")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site)
    end
    activate_kiosk(create(:kiosk, site: site))

    click_button "J'ai un rendez-vous"
    email!("appointment-email", "marie@radium.example")
    expect(page).to have_css("[data-testid='identity-confirm']", text: "Marie C. ?")
    escape
    expect(page).to have_css("[data-testid='identity-confirm']", text: "Marie C. ?")
    click_button "Ce n'est pas moi"

    click_button "J'ai un rendez-vous"
    email!("appointment-email", "labo@radium.example")
    expect(page).to have_button("Paul L.").and have_button("Irène L.")
    escape
    expect(page).to have_button("Paul L.")
    click_button "Aucun de ces noms"

    click_button "Je suis déjà venu·e"
    email!("returning-email", "jean@exemple.ch")
    expect(page).to have_css("[data-testid='returning-card']") # point 2 de la fiche V2 : la fiche, plus « Jean S. ? »
    escape
    expect(page).to have_css("[data-testid='returning-card']")
    click_button "Ce n'est pas moi"

    click_button "Je quitte le bâtiment"
    email!("departure-email", "lise@exemple.ch")
    expect(page).to have_css("[data-testid='departure-confirm']", text: "Lise M. ?")
    escape
    expect(page).to have_css("[data-testid='departure-confirm']")
    expect(with_tenant(acme) { [ CheckIn.where(left_at: nil).pluck(:id), CheckIn.count ] }).to eq([ [ present.id ], 2 ])
  end

  it "back-office : « Retirer » un employé déclaré, confirmation refusée (Échap), rien n'est retiré" do
    driven_by :webkit_desktop
    with_tenant(acme) { create(:site_staff, site: site, name: "Paul Durand") }
    sign_in_through_ui("b.keller")
    visit "/app#/admin/site_staff"
    within("[data-testid='site-staff-rows']") do
      dismiss_confirm { click_button "Retirer" }
    end
    expect(page).to have_css("[data-testid='site-staff-rows']", text: "Paul Durand")
    expect(with_tenant(acme) { SiteStaff.current.count }).to eq(1)
  end

  it "back-office : modification en ligne d'un employé déclaré, Échap annule, rien n'est enregistré" do
    driven_by :webkit_desktop
    staff = with_tenant(acme) { create(:site_staff, site: site, name: "Paul Durand", department: "Logistique") }
    sign_in_through_ui("b.keller")
    visit "/app#/admin/site_staff"
    within("[data-testid='site-staff-rows'] tr[data-staff='#{staff.public_id}']") { click_button "Modifier" }
    field = find("input[aria-label='Service : Paul Durand']")
    field.fill_in(with: "Atelier")
    escape
    expect(page).to have_no_css("input[aria-label='Service : Paul Durand']")
    expect(page).to have_css("[data-testid='site-staff-rows']", text: "Logistique")
    expect(with_tenant(acme) { [ staff.reload.department, AuditEvent.where(action: "site_staff.updated").count ] }).to eq([ "Logistique", 0 ])
  end
end
