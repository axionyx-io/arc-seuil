# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : §7.5-a, §7.5-f, ADM-03 (refonte visuelle du 27/11, étape 4 : garde de non-régression). Sur la
# démo du 27/11, le champ « Adresse professionnelle » de la connexion unique faisait 2123 px de large (page de 2667 px à
# 1440 px, 2155 px au téléphone) : Rails pose size="254" avec maxlength et le champ, dans une grille, n'était pas borné.
# Aucune page de l'inventaire (pages publiques, connexion et second facteur, lien visiteur, borne, chaque écran du
# back-office et chaque fiche) ne défile en largeur, à 390 px comme à 1440 px, et aucun champ, bouton, image ou tableau
# ne sort de son parent. Un tableau large dans une zone qui défile volontairement (overflow auto) n'est pas compté.
RSpec.describe "Aucune page ne déborde en largeur (390 et 1440 px)", :midday, :roles, type: :system do
  include KioskHelpers

  # Largeurs propres à CETTE spec (lot du 11/12, item 5) : une constante dans describe fuit au niveau racine, et la
  # spec chargée ensuite (field_button_alignment) la redéfinissait (« already initialized constant WIDTHS »).
  def viewports = { 390 => 844, 1440 => 900 }
  OVERFLOW_JS = <<~JS # rubocop:disable RSpec/LeakyConstantDeclaration
    (() => {
      const de = document.documentElement; const vw = de.clientWidth; const out = [];
      const scrolls = (el) => { for (let p = el.parentElement; p && p !== document.body; p = p.parentElement) if (/(auto|scroll)/.test(getComputedStyle(p).overflowX)) return true; return false; };
      for (const el of document.querySelectorAll("body *")) {
        const r = el.getBoundingClientRect();
        if (r.width <= 1 || r.height <= 1 || r.right <= 0 || r.left >= vw || scrolls(el)) continue;
        const name = el.tagName.toLowerCase() + (el.id ? "#" + el.id : "") + (el.getAttribute("name") ? "[" + el.getAttribute("name") + "]" : "");
        if (r.right > vw + 1 || r.left < -1) { out.push(name + " sort de la fenêtre (" + Math.round(r.left) + "→" + Math.round(r.right) + ")"); continue; }
        if (/^(INPUT|SELECT|TEXTAREA|BUTTON|IMG|TABLE)$/.test(el.tagName) && el.parentElement) {
          const pr = el.parentElement.getBoundingClientRect();
          if (r.right > pr.right + 1 || r.left < pr.left - 1) out.push(name + " sort de son parent");
        }
      }
      return { scroll: de.scrollWidth, client: vw, offenders: out.slice(0, 5) };
    })()
  JS

  let(:acme) { Tenant.find_by!(slug: "acme") }

  before do
    Seuil::Seeds::Demo.new.run
    map_groups!(acme)
    resolve_idp_publicly!
    configure_oidc!(acme, FakeOidc::Idp.new(name: "acme").stub!)
  end

  def measure(label)
    viewports.to_h do |width, height|
      page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: height }) }
      sleep 0.3
      m = page.evaluate_script(OVERFLOW_JS)
      [ "#{label} @#{width}", m["scroll"] <= m["client"] && m["offenders"].empty? ? :ok : m ]
    end
  end

  def visit_and_measure(label, path)
    visit path
    expect(page).to have_css("body", wait: 10)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
    measure(label)
  end

  it "pages publiques, connexion (avec connexion unique) et second facteur" do
    results = {}
    results.merge!(visit_and_measure("connexion", "/app/session/new"))
    results.merge!(visit_and_measure("connexion par la racine", "/"))
    results.merge!(visit_and_measure("connexion en allemand", "/app/session/new?locale=de"))
    %w[400 403 404 406-unsupported-browser 410 422 429 500].each { |code| results.merge!(visit_and_measure("erreur #{code}", "/#{code}.html")) }
    # Une adresse inexistante sert public/404.html en production (mesurée ci-dessus) ; en test, Rails montre sa page de
    # diagnostic à la place : elle n'est pas mesurée.
    results.merge!(visit_and_measure("lien expiré", "/visit/lien-invalide"))
    results.merge!(visit_and_measure("activation de la borne", "/kiosk"))

    acme.update!(two_factor_required: true)
    visit "/app/session/new?locale=fr"
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='totp-qr']", wait: 10)
    results.merge!(measure("enrôlement au second facteur"))
    expect(results.reject { |_, v| v == :ok }).to eq({})
  end

  it "lien visiteur et borne activée" do
    results = {}
    token = ActsAsTenant.with_tenant(acme) do
      vv = VisitVisitor.joins(:visit).order("visits.scheduled_at").first
      VisitLink.issue!(visit: vv.visit, visitor: vv.visitor, purpose: "sign", uses: 20, ttl: 1.day).last
    end
    results.merge!(visit_and_measure("lien visiteur", "/visit/#{token}"))
    activate_kiosk(Kiosk.order(:id).first)
    expect(page).to have_css("[data-testid='kiosk-screen']", wait: 15)
    results.merge!(measure("accueil de la borne"))
    expect(results.reject { |_, v| v == :ok }).to eq({})
  end

  it "chaque écran et chaque fiche du back-office" do
    sign_in_through_ui("b.keller")
    expect(page).to have_css("main", wait: 15)
    results = {}
    BackOfficeViews::ALL.each { |route| results.merge!(visit_and_measure("back-office #{route}", "/app#{route == '/' ? '' : "##{route}"}")) }
    BackOfficeViews::DETAILS.each do |list, prefix|
      visit "/app##{list}"
      find("main a[href^='#{prefix}']:not([href$='/new'])", match: :first, wait: 15).click
      expect(page).to have_current_path(/#{Regexp.escape(prefix)}(?!new)/, url: true)
      page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
      results.merge!(measure("fiche #{list}"))
    end
    expect(results.reject { |_, v| v == :ok }).to eq({})
  end
end
