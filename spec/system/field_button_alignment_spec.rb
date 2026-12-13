# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : V2-12 (Axionyx 02/12 : « les boutons ne sont pas centrés avec les champs textes, donc ça, c'était
# moche … à changer. Clairement »), CDC de la V2 point 12 E1, P2, P3 ; §7.5 (interface), ADR-0027.
# Robot de mesure : sur chaque vue du back-office (BackOfficeViews::ALL, la liste du robot CSP, plus chaque fiche), sur la
# borne (accueil, « J'ai un rendez-vous », « Je pars », identité d'un visiteur sans rendez-vous) et sur le lien visiteur
# (chaque finalité), en 1440 et 390 px de large, en français, allemand et anglais, il relève TOUTES les paires champ
# (input, select) + bouton posées sur la même rangée (boîtes qui se chevauchent verticalement, côte à côte, dans le même
# conteneur et la même cellule de tableau) et exige : écart des centres verticaux ≤ 1 px et hauteurs égales (± 1 px).
# Puis il repasse avec un message d'erreur (deux lignes) posé sous chaque champ mesuré, comme une erreur de validation ou
# une aide : l'alignement ne doit pas bouger. Aucune liste de paires attendue n'est tenue à la main : tout ce qui est à
# l'écran est mesuré ; le nombre de paires mesurées est imprimé (preuve que le robot a vu quelque chose).
RSpec.describe "Boutons alignés sur les champs de la même rangée (V2-12)", :midday, :roles, type: :system do
  include KioskHelpers

  # Largeurs propres à CETTE spec (lot du 11/12, item 5) : une constante dans describe fuit au niveau racine et
  # écrasait celle de no_horizontal_overflow (« already initialized constant WIDTHS »).
  def viewports = { 1440 => 900, 1024 => 768, 390 => 844 }
  LOCALES = %w[fr de en].freeze # rubocop:disable RSpec/LeakyConstantDeclaration
  CAPTURES = Rails.root.join(ENV.fetch("SEUIL_CAPTURES_DIR", "tmp/recette/captures"), "v2-12") # rubocop:disable RSpec/LeakyConstantDeclaration

  # Mesure des paires champ + bouton : spec/support/field_button_measure.rb (partagée avec la passe WebKit du Studio).
  MEASURE_JS = FieldButtonMeasure::MEASURE_JS # rubocop:disable RSpec/LeakyConstantDeclaration

  # Rangées en ligne (.form--inline, .filters, form.inline), geste réel du 02/12 au soir (bouton « Enregistrer le n° » renvoyé
  # SOUS son champ, écart de 44 px, invisible pour la mesure des seules paires déjà côte à côte) : à 1024 et 1440 px, chaque
  # bouton d'une rangée qui porte un champ est sur la MÊME ligne qu'un champ ; à 390 px, un bouton passé sous les champs
  # est empilé proprement : au plus 20 px sous le bloc du champ qui le précède (libellé, champ, aide compris).
  WRAP_JS = <<~JS # rubocop:disable RSpec/LeakyConstantDeclaration
    ((wide) => {
      const visible = (el) => {
        const r = el.getBoundingClientRect(); const cs = getComputedStyle(el);
        return r.width > 1 && r.height > 1 && cs.visibility !== "hidden" && cs.display !== "none" && !el.closest("[hidden]");
      };
      const fieldSel = 'input:not([type=checkbox]):not([type=radio]):not([type=hidden]):not([type=file]):not([type=color]):not([type=range]), select';
      const buttonSel = 'button, a.button, input[type=submit], input[type=button]';
      const name = (el) => el.tagName.toLowerCase() + " «" + (el.textContent || el.value || "").trim().slice(0, 30) + "»";
      const bad = []; let rows = 0;
      // Élément de la rangée : l'enfant DIRECT du conteneur qui contient l'élément (même définition que la règle CSS). Un
      // formulaire empilé dans un fieldset (« Dupliquer ce type ») n'est pas une rangée en ligne.
      const item = (row, el) => { let n = el; while (n && n.parentElement !== row) n = n.parentElement; return n; };
      for (const row of [...document.querySelectorAll(".form--inline, .filters, form.inline")].filter(visible)) {
        const isField = (n) => n && (n.matches(fieldSel) || (n.matches("label, .field") && n.querySelector(fieldSel)));
        const fields = [...row.querySelectorAll(fieldSel)].filter(visible).filter((f) => isField(item(row, f)));
        // Groupe d'actions (.actions : périodes, exports) : sur sa propre ligne par conception, hors de ce contrôle.
        const own = [...row.querySelectorAll(buttonSel)].filter(visible)
          .filter((b) => { const it = item(row, b); return it && !isField(it) && !it.matches(".actions"); });
        if (!fields.length || !own.length) continue;
        rows += 1;
        for (const b of own) {
          // Visible et utilisable SANS défiler en largeur : zones à défilement remises à
          // gauche, seul le défilement vertical de la page est permis.
          document.querySelectorAll(".table-scroll").forEach((el) => (el.scrollLeft = 0));
          window.scrollBy(0, b.getBoundingClientRect().top - innerHeight / 2);
          const br = b.getBoundingClientRect();
          // Bouton recouvert (colonne d'actions collante d'un tableau, autre bloc) : son centre doit être à lui.
          const hit = document.elementFromPoint(br.left + br.width / 2, br.top + br.height / 2);
          if (hit && !b.contains(hit)) bad.push(name(b) + " recouvert par " + hit.tagName.toLowerCase() + (hit.className ? "." + String(hit.className).split(" ")[0] : ""));
          const same = fields.some((f) => { const fr = f.getBoundingClientRect(); return Math.min(fr.bottom, br.bottom) - Math.max(fr.top, br.top) > 0; });
          if (same) continue;
          const blocks = [...row.children].filter(visible).map((c) => c.getBoundingClientRect()).filter((r) => r.bottom <= br.top + 1);
          const gap = blocks.length ? br.top - Math.max(...blocks.map((r) => r.bottom)) : 0;
          if (wide) bad.push(name(b) + " renvoyé sous les champs (écart " + gap.toFixed(1) + " px)");
          else if (gap > 20) bad.push(name(b) + " empilé à " + gap.toFixed(1) + " px sous son champ");
        }
      }
      return { rows, bad };
    })
  JS

  let(:acme) { Tenant.find_by!(slug: "acme") }

  before do
    Seuil::Seeds::Demo.new.run
    map_groups!(acme)
    # « Sur site » en mode « numéro » (entité nouvelle, V2-13) avec un présent : la rangée « Badge n° » + « Enregistrer le n° »
    # est mesurée (geste réel du 02/12 : bouton renvoyé sous le champ dans la cellule du tableau).
    acme.update!(badge_mode: "number")
    ActsAsTenant.with_tenant(acme) do
      site = acme.sites.order(:id).first
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:check_in, visit: visit, site: site, arrived_at: 1.hour.ago)
    end
    FileUtils.mkdir_p(CAPTURES)
  end

  # Mesure la page affichée aux deux largeurs, sans puis avec erreur sous les champs ; capture de chaque largeur.
  def measure(label, results, totals)
    viewports.each do |width, height|
      page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: height }) }
      sleep 0.3
      [ false, true ].each do |inject|
        m = page.evaluate_script("#{MEASURE_JS.strip}(#{inject})")
        key = "#{label} @#{width}#{' avec erreur' if inject}"
        totals[key] = m["pairs"]
        results[key] = m["bad"] if m["bad"].any?
        capture_rows(key) if m["pairs"].positive?
      end
      w = page.evaluate_script("#{WRAP_JS.strip}(#{width >= 1024})")
      key = "#{label} @#{width} rangées"
      totals[key] = w["rows"]
      results[key] = w["bad"] if w["bad"].any?
      page.execute_script("document.querySelectorAll('[data-robot-error]').forEach((e) => e.remove())")
    end
  end

  # SEUIL_ALIGN_CAPTURES=1 : image de chaque rangée mesurée (français seulement, sans et avec erreur), à relire à l'œil.
  def capture_rows(key)
    return unless ENV["SEUIL_ALIGN_CAPTURES"] == "1" && key.start_with?("fr ")

    page.driver.with_playwright_page do |pw|
      pw.locator("[data-robot-row]").all.each_with_index do |row, index|
        row.screenshot(path: CAPTURES.join("#{key.parameterize}-#{index + 1}.png").to_s)
      end
    end
  end

  def settle(selector = "main, [data-testid=kiosk-screen], [data-testid=tenant-name], body")
    expect(page).to have_css(selector, wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
    sleep 0.2
  end

  # pairs_required : le back-office a des rangées champ + bouton (barres de filtres, formulaires en ligne) ; un robot qui
  # n'en verrait aucune serait aveugle. La borne et le lien visiteur empilent champs et boutons (aucune paire côte à côte
  # au 02/12) : le nombre est imprimé et toute paire qui y apparaîtrait est mesurée de la même façon.
  def report(results, totals, pairs_required: true)
    rows, pairs = totals.partition { |k, _| k.end_with?(" rangées") }.map(&:to_h)
    puts "\n[V2-12] paires champ + bouton mesurées : #{pairs.values.sum} sur #{pairs.size} mesures (#{pairs.count { |_, n| n.positive? }} avec au moins une paire)"
    puts "[V2-12] rangées en ligne contrôlées (bouton sur la ligne du champ, ou empilé proprement à 390) : #{rows.values.sum} sur #{rows.size} mesures"
    totals.select { |_, n| n.positive? }.each { |k, n| puts "  #{k} : #{n}" }
    expect(pairs.values.sum).to be_positive if pairs_required
    expect(totals).not_to be_empty
    expect(results).to eq({})
  end

  it "back-office : chaque écran et chaque fiche, FR/DE/EN, 1440 et 390 px, avec et sans erreur" do
    results = {}
    totals = {}
    sign_in_through_ui("b.keller")
    expect(page).to have_css("main", wait: 15)
    LOCALES.each do |locale|
      BackOfficeViews::ALL.each_with_index do |route, index|
        visit "/app?locale=#{locale}&ecran=#{index}#{route == '/' ? '' : "##{route}"}"
        settle
        measure("#{locale} #{route}", results, totals)
      end
      BackOfficeViews::DETAILS.each do |list, prefix|
        visit "/app?locale=#{locale}##{list}"
        find("main a[href^='#{prefix}']:not([href$='/new'])", match: :first, wait: 15).click
        expect(page).to have_current_path(/#{Regexp.escape(prefix)}(?!new)/, url: true)
        settle
        measure("#{locale} fiche #{list}", results, totals)
      end
    end
    report(results, totals)
  end

  it "borne et lien visiteur, FR/DE/EN, 1440 et 390 px, avec et sans erreur" do # rubocop:disable RSpec/ExampleLength -- parcours de toutes les pages publiques
    results = {}
    totals = {}
    token = ActsAsTenant.with_tenant(acme) do
      vv = VisitVisitor.joins(:visit).order("visits.scheduled_at").first
      VisitLink::PURPOSES.to_h { |purpose| [ purpose, VisitLink.issue!(visit: vv.visit, visitor: vv.visitor, purpose: purpose, uses: 50, ttl: 1.day).last ] }
    end
    # Borne d'abord : l'activation est en français (le lien visiteur pose ensuite la langue choisie).
    visit "/kiosk?locale=fr"
    settle
    measure("fr borne activation", results, totals)
    activate_kiosk(acme.sites.first.kiosks.order(:id).first)
    expect(page).to have_css("[data-testid='kiosk-screen']", wait: 15)
    LOCALES.each do |locale|
      %w[announced leaving unannounced].each do |action|
        find(".lang__button[lang='#{locale}']").click if page.has_css?(".lang__button[lang='#{locale}']", wait: 2)
        settle("[data-testid=kiosk-screen]")
        measure("#{locale} borne accueil", results, totals) if action == "announced"
        find("[data-action='#{action}']").click
        settle("[data-testid=kiosk-screen]")
        if action == "unannounced" && page.has_css?("[data-testid=kiosk-screen] button.kiosk-choice", wait: 3)
          find("[data-testid=kiosk-screen] button.kiosk-choice", match: :first).click # premier type : écran d'identité
          settle("[data-testid=kiosk-screen]")
        end
        measure("#{locale} borne #{action}", results, totals)
        visit "/kiosk"
        expect(page).to have_css("[data-testid='kiosk-screen']", wait: 15)
      end
    end
    LOCALES.each do |locale|
      token.each do |purpose, value|
        visit "/visit/#{value}?locale=#{locale}"
        settle
        measure("#{locale} lien #{purpose}", results, totals)
      end
    end
    report(results, totals, pairs_required: false)
  end
end
