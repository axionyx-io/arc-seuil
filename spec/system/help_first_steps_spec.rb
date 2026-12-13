# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : CDC §7.5 (ergonomie et accessibilité, WCAG 2.1 AA) ; ADR-0027 étape 3 (aide contextuelle « ? »
# et premier usage guidé). Chaque écran du routeur a son texte d'aide en FR, DE et EN ; dans le navigateur, le « ? »
# de chaque écran ouvre CE texte, le focus y entre et Échap le rend au bouton ; les premiers pas suivent le rôle,
# mènent à l'écran annoncé, se masquent durablement et se rouvrent depuis le menu du compte ; axe sans violation.
RSpec.describe "Aide contextuelle et premiers pas (ADR-0027, §7.5)", type: :system do
  # rubocop:disable RSpec/LeakyConstantDeclaration
  ROUTES = File.read(Rails.root.join("app/frontend/app/router.ts")).scan(/path:\s*"([^"]+)",\s*name:\s*"([a-z_]+)"/m).to_h.invert
  HELP = %w[fr de en].to_h { |l| [ l, JSON.parse(File.read(Rails.root.join("app/frontend/locales/#{l}.json"))).dig("app", "help", "screens") ] }
  # rubocop:enable RSpec/LeakyConstantDeclaration

  let(:acme) { Tenant.find_by!(slug: "acme") }

  before { Seuil::Seeds::Demo.new.run }

  def settle
    expect(page).to have_css("main", wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
  end

  def focused_inside?(selector) = page.evaluate_script("!!document.activeElement.closest(#{selector.to_json})")

  # Ouvre l'aide de l'écran courant, vérifie son texte, le focus, puis la ferme par Échap.
  def check_help(name)
    find("[data-testid='help-toggle']").click
    expect(page).to have_css("[data-testid='help-panel']", text: HELP["fr"].fetch(name))
    expect(focused_inside?("[data-testid='help-panel']")).to be(true), name
    find("[data-testid='help-panel']").send_keys(:escape)
    expect(page).to have_no_css("[data-testid='help-panel']")
    expect(page.evaluate_script("document.activeElement.dataset.testid")).to eq("help-toggle"), name
  end

  it "a un texte d'aide pour chacun des 34 écrans du routeur (dont « Employés déclarés » de la V2-1, le « Studio de la tablette », V2-17/18, « Mes notifications », « Webhooks », « Colis » et « Approbations », lot 4, et l'écran « introuvable » du 27/11), dans les trois langues, sans texte orphelin" do
    expect(ROUTES.size).to eq(34)
    HELP.each do |locale, texts|
      expect(texts.keys).to match_array(ROUTES.keys), locale
      expect(texts.values).to all(be_a(String).and(satisfy { |text| text.length.between?(30, 260) })), locale
    end
  end

  it "ouvre sur chaque écran SON texte d'aide, y met le focus, et Échap le rend au bouton" do
    sign_in_through_ui("b.keller")
    expect(page).to have_css("[data-testid='signed-in']")
    evacuation = ActsAsTenant.with_tenant(acme) { create(:evacuation, site: Site.find_by!(name: "Acme SA — siège"), drill: true) }
    ids = ActsAsTenant.with_tenant(acme) do
      { "visit" => Visit.first!.public_id, "site" => acme.sites.first!.public_id, "policy" => Policy.first!.public_id,
        "visitor_type" => VisitorType.first!.public_id, "roll_call" => evacuation.public_id }
    end
    ROUTES.each_with_index do |(name, path), index|
      # Chargement complet à chaque écran (paramètre neutre) : la route est résolue avant le clic sur « ? » ; un simple
      # changement de fragment la résoudrait après, et le changement de route referme l'aide.
      visit "/app?ecran=#{index}##{path.sub(':id', ids.fetch(name, ''))}"
      settle
      check_help(name)
    end
  end

  it "guide l'hôte selon son rôle, mène à l'écran annoncé, se masque durablement et se rouvre depuis le compte" do
    sign_in_through_ui("d.favre")
    steps = find("[data-testid='first-steps']")
    expect(steps.all("li").map { |li| li["data-step"] }).to eq(%w[nav help visit theme]) # ni registre, ni urgence, ni réglages
    expect_accessible("accueil avec les premiers pas")
    link = find("[data-step='visit'] a")
    expect(link["aria-label"]).to eq("Ouvrir — Nouvelle visite") # nom accessible : texte visible + écran visé
    link.click
    expect(page).to have_css("[data-testid='visit-new']")

    visit "/app"
    click_button "J'ai compris, masquer"
    expect(page).to have_no_css("[data-testid='first-steps']")
    page.refresh
    expect(page).to have_css("[data-testid='signed-in']")
    expect(page).to have_no_css("[data-testid='first-steps']") # masquage retenu par le navigateur

    within("nav.sidebar") { click_link "Visites" }
    find("[data-testid='account-menu']").click
    click_button "Revoir les premiers pas"
    expect(page).to have_css("[data-testid='first-steps']")
    expect(page.evaluate_script("location.hash")).to eq("#/") # ramené à l'accueil, où vivent les premiers pas
  end

  it "montre à l'administrateur les réglages et les rôles, et l'aide ouverte reste accessible (axe)" do
    sign_in_through_ui("b.keller")
    expect(find("[data-testid='first-steps']").all("li").map { |li| li["data-step"] }).to include("settings", "roles")
    find("[data-testid='help-toggle']").click
    expect(page).to have_css("[data-testid='help-panel']")
    expect_accessible("accueil, aide ouverte et premiers pas")
  end
end
