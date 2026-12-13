# frozen_string_literal: true

# Mineur m2 du contrôle d'installation à blanc du 13/12 : à l'écran 2 de l'assistant d'installation, choisir « Serveur
# MySQL existant » laissait hôte, port et comptes dans un <details> FERMÉ (ouvert seulement au retour du serveur) : champs
# absents du rendu avant envoi, sous Chromium et WebKit. L'assistant (Rack seul, CSP sans script) est démarré ici sur son
# propre serveur et parcouru au navigateur réel : au clic et au clavier, les champs de la base existante sont rendus dès le
# choix, masqués de nouveau quand on revient à la base fournie, et gardés au retour du serveur.
require Rails.root.join("lib/seuil/installer/app").to_s

module InstallerDatabaseMode
  EXTERNAL_FIELD_IDS = %w[f-host f-port f-app_user f-app_password f-admin_user f-admin_password
                          tls-required tls-verify tls-disabled].freeze
end

RSpec.shared_context "with the installer database step" do
  let(:installer_dir) { Dir.mktmpdir("seuil-installer-m2") }
  let(:installer_token) { "t" * 64 }
  let(:installer_app) do
    store = Seuil::Installer::ConfigStore.new(installer_dir).tap(&:generate!)
    check = Class.new do
      def initialize(*, **) = nil
      def call = Seuil::Installer::DatabaseCheck::Result.new(status: :ok, account: :app)
    end
    Seuil::Installer::App.new(store: store, token: installer_token, check_class: check)
  end
  let(:installer_server) { Capybara::Server.new(installer_app, port: nil).boot }

  after { FileUtils.remove_entry(installer_dir) if File.directory?(installer_dir) }

  def installer_url(path) = "http://#{installer_server.host}:#{installer_server.port}#{path}"

  def open_database_step!(lang)
    visit installer_url("/install?lang=#{lang}")
    fill_in "f-token", with: installer_token
    find("button[type=submit]").click
    expect(page).to have_css("#mode-external", visible: :all)
  end

  # Champs de la base existante RÉELLEMENT rendus (visibles et boîte non vide, pas seulement présents dans le DOM).
  def rendered_external_ids
    page.evaluate_script(<<~JS)
      #{InstallerDatabaseMode::EXTERNAL_FIELD_IDS.to_json}.filter(id => {
        const el = document.getElementById(id);
        if (!el) return false;
        // Un champ d'un <details> fermé garde une boîte non vide sous Chromium (contenu en content-visibility: hidden) :
        // checkVisibility() seule le dit masqué ; la boîte vide reste exigée en plus.
        const r = el.getBoundingClientRect();
        const seen = el.checkVisibility ? el.checkVisibility({ contentVisibilityAuto: true, visibilityProperty: true })
                                        : getComputedStyle(el).visibility !== "hidden";
        return seen && r.width > 0 && r.height > 0;
      })
    JS
  end

  def set_viewport(width, height)
    page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: height }) }
  end

  # Un défaut par cas : [moteur-libre] langue, largeur, geste, attendu.
  def database_mode_faults
    faults = []
    { 1280 => 800, 390 => 844 }.each do |width, height|
      %w[fr de en].each do |lang|
        set_viewport(width, height)
        open_database_step!(lang)
        tag = "#{lang} #{width}px"
        faults << "#{tag} base fournie : champs externes rendus #{rendered_external_ids}" unless rendered_external_ids.empty?

        find("label[for=mode-external]").click
        missing = InstallerDatabaseMode::EXTERNAL_FIELD_IDS - rendered_external_ids
        faults << "#{tag} clic « existant » : non rendus #{missing}" unless missing.empty?

        find("label[for=mode-bundled]").click
        faults << "#{tag} retour « fournie » : encore rendus #{rendered_external_ids}" unless rendered_external_ids.empty?

        # Clavier : flèche dans le groupe de boutons radio, puis Tab : nom de la base, puis hôte.
        page.execute_script("document.getElementById('mode-bundled').focus()")
        page.driver.with_playwright_page { |pw| pw.keyboard.press("ArrowDown") }
        checked = page.evaluate_script("document.getElementById('mode-external').checked")
        faults << "#{tag} flèche : « existant » non coché" unless checked
        page.driver.with_playwright_page { |pw| 2.times { pw.keyboard.press("Tab") } }
        focused = page.evaluate_script("document.activeElement && document.activeElement.id")
        faults << "#{tag} clavier : Tab x2 sur « #{focused} », attendu f-host" unless focused == "f-host"
        missing = InstallerDatabaseMode::EXTERNAL_FIELD_IDS - rendered_external_ids
        faults << "#{tag} clavier : non rendus #{missing}" unless missing.empty?

        # Retour du serveur (« Tester ») : choix et champs gardés. Sans champ rendu, impossible de le saisir : le cas
        # est déjà compté, on passe à la langue suivante.
        unless rendered_external_ids.include?("f-host")
          page.driver.with_playwright_page { |pw| pw.context.clear_cookies }
          next
        end
        fill_in "f-host", with: "db.exemple.ch"
        fill_in "f-app_user", with: "app"
        fill_in "f-app_password", with: "mot-de-passe-app-1"
        fill_in "f-admin_user", with: "mig"
        fill_in "f-admin_password", with: "mot-de-passe-mig-1"
        find("button[value=test]").click
        expect(page).to have_css("[role=status], [role=alert]")
        missing = InstallerDatabaseMode::EXTERNAL_FIELD_IDS - rendered_external_ids
        faults << "#{tag} retour du serveur : non rendus #{missing}" unless missing.empty?
        faults << "#{tag} retour du serveur : hôte perdu" unless find_field("f-host").value == "db.exemple.ch"

        page.driver.with_playwright_page { |pw| pw.context.clear_cookies }
      end
    end
    faults
  end
end
