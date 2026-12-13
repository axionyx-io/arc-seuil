# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-01 (registre : statuts parti, annulé, absent ; heures d'arrivée et de sortie ; hôte), REC-02
# (« Sur site » filtrable par entité), URG-01 (liste d'urgence avec hôte, entreprise et heure d'arrivée), URG-02
# (évacuation horodatée), URG-04 (exercice distinct d'une alarme réelle, à l'écran comme sur papier), URG-05 (version
# imprimable SUIVIE : PDF téléchargé avec la session et lu). Heures attendues dans le fuseau du site.
RSpec.describe "Parcours : registre, présents et liste d'urgence (REC-01, REC-02, URG-01, URG-02, URG-04, URG-05)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:zone) { Time.find_zone("Europe/Zurich") }
  let(:arrived_at) { zone.now.change(hour: 9, min: 5) }

  before { map_groups!(acme) }

  def visit_today(tenant, site, last_name, status, host:, company: nil, arrived_at: nil, left_at: nil)
    with_tenant(tenant) do
      visit = create(:visit, site: site, scheduled_at: zone.now.change(hour: 9), status: status, host_user: create(:user, name: host))
      visitor = create(:visitor, first_name: "Marie", last_name: last_name, company: company)
      create(:visit_visitor, visit: visit, visitor: visitor, status: status)
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: arrived_at, left_at: left_at) if arrived_at
    end
  end

  def follow(href)
    page.driver.with_playwright_page do |pw|
      response = pw.context.request.get(URI.join(page.current_url, href).to_s)
      [ response.status, response.headers["content-type"].to_s.split(";").first, response.body ]
    end
  end

  def pdf_text(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join("\n")

  def hold(selector, ms)
    page.driver.with_playwright_page do |playwright|
      box = playwright.locator(selector).bounding_box
      playwright.mouse.move(box["x"] + 20, box["y"] + 20)
      playwright.mouse.down
      sleep ms / 1000.0
      playwright.mouse.up
    end
  end

  it "montre au registre les statuts parti, annulé et absent, les heures d'arrivée et de sortie et l'hôte" do
    site = create(:site, name: "Acme — siège", tenants: [ acme ])
    visit_today(acme, site, "Curie", "left", host: "Paul Langevin", arrived_at: arrived_at, left_at: zone.now.change(hour: 10, min: 40))
    visit_today(acme, site, "Meitner", "cancelled", host: "Otto Hahn")
    visit_today(acme, site, "Noether", "no_show", host: "Emmy Fischer")
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" }
    rows = { "Curie" => [ "Paul Langevin", "Partie", "09:05", "10:40" ], "Meitner" => [ "Otto Hahn", "Annulée" ],
             "Noether" => [ "Emmy Fischer", "Absente" ] }
    rows.each do |name, (host, status, *times)|
      row = find("[data-testid='registry-rows'] tr", text: "Marie #{name}")
      expect(row.find(".cell-host")).to have_text(host)
      expect(row).to have_text(status)
      expect(row.find(".cell-passage").text.scan(/\d{2}:\d{2}/)).to eq(times)
    end
  end

  it "filtre « Sur site » par entité sur un accueil commun" do
    hall = create(:site, name: "Hall commun", tenants: [ acme, globex ])
    [ acme, globex ].each do |tenant|
      site_tenant = hall.site_tenant_for(tenant)
      site_tenant.update!(settings: site_tenant.site_settings.merge(shared_registry: true).to_h)
    end
    visit_today(acme, hall, "Curie", "arrived", host: "Paul Langevin", arrived_at: arrived_at)
    visit_today(globex, hall, "Planck", "arrived", host: "Max Born", arrived_at: arrived_at)
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Sur site" }
    within("[data-testid='presence-rows']") { expect(page).to have_content("Marie Curie").and have_content("Marie Planck") }
    select "Globex SA", from: "Entité"
    within("[data-testid='presence-rows']") { expect(page).to have_content("Marie Planck").and have_no_content("Curie") }
    select "Acme SA", from: "Entité" # les autres entités restent proposées (corrigé)
    within("[data-testid='presence-rows']") { expect(page).to have_content("Marie Curie").and have_no_content("Planck") }
  end

  describe "liste d'urgence" do
    let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

    before { visit_today(acme, site, "Curie", "arrived", host: "Paul Langevin", company: "Radium SA", arrived_at: arrived_at) }

    def open_emergency
      sign_in_through_ui("c.rossi")
      within("nav.sidebar") { click_link "Urgence" }
      expect(page).to have_css("[data-testid='emergency-rows']", text: "Marie Curie")
    end

    it "liste chaque présent avec son hôte, son entreprise et son heure d'arrivée, à l'écran et dans le PDF suivi" do
      open_emergency
      row = find("[data-testid='emergency-rows'] tr", text: "Marie Curie")
      expect(row.all("td").map(&:text).first(4)).to eq([ "Marie Curie (Radium SA)", "Paul Langevin", "Acme SA", "09:05" ])
      status, type, body = follow(find_link("Imprimer la liste (PDF)")[:href])
      expect([ status, type ]).to eq([ 200, "application/pdf" ])
      text = pdf_text(body)
      expect(text).to include("Liste d'urgence").and include("Marie Curie").and include("Radium SA").and include("Paul Langevin")
      expect(text).to include(I18n.l(arrived_at, format: :short, locale: :fr)).and include("Acme — siège")
      expect(text).not_to include("ÉVACUATION EN COURS") # aucune évacuation ouverte : liste simple
    end

    it "lance une évacuation réelle horodatée, distincte de l'exercice à l'écran comme dans le PDF imprimé" do
      open_emergency
      uncheck "Exercice (pas une alarme réelle)"
      expect(page).to have_button("LANCER L'ÉVACUATION")
      hold("[data-testid='hold-button']", 1800)
      expect(page).to have_css("[data-testid='banner-real']", text: "ÉVACUATION EN COURS")
      expect(page).to have_no_css("[data-testid='banner-drill']")
      evacuation = with_tenant(acme) { Evacuation.sole }
      expect(evacuation.drill).to be(false)
      expect(page).to have_content("Lancée à #{evacuation.started_at.in_time_zone(zone).strftime('%H:%M')} par Chiara Rossi (Acme SA).")
      text = pdf_text(follow(find_link("Imprimer la liste (PDF)")[:href]).last)
      expect(text).to include("ÉVACUATION EN COURS").and include("Non retrouvé").and include("Évacuation lancée le")
      expect(text).not_to include("EXERCICE")
      started = CrossTenant::AuditTrail.events_for(acme).select { |event| event.action == "evacuation.started" }
      expect(started.map { |event| event.after_data["drill"] }).to eq([ false ])
    end

    it "marque l'exercice comme tel dans le PDF imprimé, jamais comme une alarme réelle (contre-épreuve)" do
      open_emergency
      expect(page).to have_checked_field("Exercice (pas une alarme réelle)") # l'exercice est le choix par défaut
      hold("[data-testid='hold-button']", 1800)
      expect(page).to have_css("[data-testid='banner-drill']", text: "EXERCICE")
      expect(page).to have_no_css("[data-testid='banner-real']")
      text = pdf_text(follow(find_link("Imprimer la liste (PDF)")[:href]).last)
      expect(text).to include("EXERCICE — PAS UNE ALARME RÉELLE")
      expect(text).not_to include("ÉVACUATION EN COURS")
      expect(with_tenant(acme) { Evacuation.sole.drill }).to be(true)
    end
  end
end
