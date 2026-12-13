# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Captures de l'interface pour la validation visuelle (langage visuel de bobine, ADR-0027) : mêmes écrans, mêmes
# données, avant et après. Données : seeds de démonstration (Acme SA, Globex SA), plus 24 visites du jour aux noms et
# sociétés très longs (arrivées au poste pour une partie des visites du matin) pour des listes pleines et une troncature visible. Écrans × iPad paysage et
# téléphone × thème clair et sombre (préférence du système émulée). Lancement :
#   docker compose run --rm -e RAILS_ENV=test -e SEUIL_CAPTURES=avant web bin/rspec spec/system/ui_captures_spec.rb
# Sortie : tmp/recette/ui-bobine/<avant|apres>/<écran>_<appareil>_<thème>[_pleine-page].png
RSpec.describe "Captures de l'interface (ADR-0027)", :midday, :ui_captures, type: :system do
  LONG_NAMES = [ # rubocop:disable RSpec/LeakyConstantDeclaration
    [ "Maximilian-Alexander", "von Hohenzollern-Sigmaringen", "Laboratoires pharmaceutiques réunis de Suisse occidentale SA" ],
    [ "Anne-Sophie", "Wolfeschlegelsteinhausen-Bergerdorff", "Bureau d'ingénieurs en génie civil et environnement Sàrl" ],
    [ "Jean", "Dupont", "Acme Logistique" ], [ "Maria", "Rossi-Bianchi", "Studio di architettura Rossi-Bianchi & Partner" ],
    [ "Lukas", "Müller", "Müller Haustechnik AG" ], [ "Fatima", "El Amrani", "Traductions juridiques et techniques El Amrani" ]
  ].freeze
  SCREENS = { "accueil" => "/app", "registre" => "/app#/registry" }.freeze # rubocop:disable RSpec/LeakyConstantDeclaration
  # Jeu complet (SEUIL_CAPTURES=complet, étape 3) : toutes les vues du back-office.
  # rubocop:disable RSpec/LeakyConstantDeclaration
  FULL = %w[
    / /visits /visits/new /emergency /presence /registry /visitors /audit /statistics /watchlist /admin/tenant
    /admin/notifications /admin/integrations /admin/directory /admin/roles /admin/retention /admin/email_templates
    /admin/sites /admin/policies /admin/visitor_types /admin/api_tokens /admin/data_subjects
  ].to_h { |route| [ route == "/" ? "accueil" : route.delete_prefix("/").tr("/", "-"), "/app#{route == '/' ? '' : "##{route}"}" ] }.freeze
  # rubocop:enable RSpec/LeakyConstantDeclaration
  DEVICES = { "ipad" => :ipad_landscape, "mobile" => :mobile }.freeze # rubocop:disable RSpec/LeakyConstantDeclaration

  let(:phase) { ENV.fetch("SEUIL_CAPTURES") }
  let(:out) { Rails.root.join("tmp/recette/ui-bobine", phase) }
  let(:screens) { phase == "complet" ? FULL : SCREENS }

  before do
    Seuil::Seeds::Demo.new.run
    acme = Tenant.find_by!(slug: "acme")
    ActsAsTenant.with_tenant(acme) do
      site = Site.find_by!(name: "Acme SA — siège")
      host = User.find_by!(login: "d.favre")
      type = VisitorType.find_by!(key: "visitor")
      24.times do |i|
        first, last, company = LONG_NAMES[i % LONG_NAMES.size]
        visitor = Visitor.create!(first_name: first, last_name: "#{last} #{i + 1}", company: company)
        at = Time.current.change(hour: 8 + (i % 9), min: (i * 7) % 60)
        visit = Visit.create!(site: site, host_user: host, created_by: host, visitor_type: type, scheduled_at: at, duration_min: 90,
                              purpose: "Réunion de coordination du projet de rénovation énergétique du bâtiment principal",
                              status: "expected")
        participation = VisitVisitor.create!(visit: visit, visitor: visitor)
        # Arrivée enregistrée comme au poste d'accueil (statuts de la visite et du participant cohérents), pour les visites
        # prévues avant midi, une sur deux.
        ArrivalRecorder.announced!(participation, site: site, origin: "desk") if i.even? && at.hour < 12
      end
    end
    FileUtils.mkdir_p(out)
  end

  # Vue réelle de l'écran (ce que voit la personne), puis la page entière (listes complètes).
  # Le kiosque interroge le serveur en continu (battement) : pas d'attente « réseau inactif » pour lui (idle: false).
  def shoot(name, idle: true)
    sleep 0.5 unless idle
    page.driver.with_playwright_page do |pw|
      pw.wait_for_load_state(state: "networkidle") if idle
      pw.screenshot(path: out.join("#{name}.png").to_s, animations: "disabled")
      pw.screenshot(path: out.join("#{name}_pleine-page.png").to_s, fullPage: true, animations: "disabled")
    end
  end

  DEVICES.each do |device, driver|
    it "photographie l'accueil et le registre sur #{device}, en clair et en sombre" do
      driven_by driver
      %w[light dark].each do |theme|
        page.driver.with_playwright_page { |pw| pw.emulate_media(colorScheme: theme) }
        sign_in_through_ui("b.keller") if theme == "light"
        screens.each do |screen, path|
          visit path
          expect(page).to have_css("main, [data-testid=registry]", wait: 15)
          sleep 0.5
          shoot("#{screen}_#{device}_#{theme == 'light' ? 'clair' : 'sombre'}")
        end
        next unless phase == "complet"

        # Aide « ? » ouverte (ADR-0027, étape 3), sur le registre ; l'accueil ci-dessus montre les premiers pas.
        visit "/app?aide=#{theme}#/registry"
        expect(page).to have_css("[data-testid=registry]", wait: 15)
        find("[data-testid='help-toggle']").click
        expect(page).to have_css("[data-testid='help-panel']")
        shoot("aide-registre_#{device}_#{theme == 'light' ? 'clair' : 'sombre'}")
      end
      expect(screens.keys.sum { |screen| Dir[out.join("#{screen}_#{device}_*.png")].size }).to eq(screens.size * 4)
      expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to be(true)
    end
  end

  # Kiosque (sans bascule : il suit le réglage de la tablette) et lien visiteur, en clair et en sombre (étape 3).
  it "photographie le kiosque et le lien visiteur, en clair et en sombre" do
    skip "jeu complet seulement" unless phase == "complet"
    driven_by :ipad_landscape
    acme = Tenant.find_by!(slug: "acme")
    kiosk = Kiosk.find_by!(name: "Tablette accueil Acme")
    token = ActsAsTenant.with_tenant(acme) do
      participation = VisitVisitor.joins(:visit).order("visits.scheduled_at DESC").first! # visite encore à venir : lien valable
      VisitLink.issue!(visit: participation.visit, visitor: participation.visitor, purpose: "sign").last
    end
    %w[light dark].each do |theme|
      suffix = theme == "light" ? "clair" : "sombre"
      page.driver.with_playwright_page { |pw| pw.emulate_media(colorScheme: theme) }
      activate_kiosk(kiosk) if theme == "light"
      visit "/kiosk"
      expect(page).to have_css("[data-testid='action-choice']", wait: 15)
      shoot("kiosque-accueil_ipad_#{suffix}", idle: false)
      find("[data-action=unannounced]").click
      expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='type']", wait: 10)
      shoot("kiosque-type_ipad_#{suffix}", idle: false)
      visit "/visit/#{token}"
      expect(page).to have_css("[data-testid=tenant-name]", wait: 15)
      shoot("lien-visiteur_ipad_#{suffix}")
    end
    expect(Dir[out.join("{kiosque,lien}-*_ipad_*.png")].size).to eq(12)
  end
end
