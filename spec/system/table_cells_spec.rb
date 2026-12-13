# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : §7.5 (ergonomie des tableaux), ADM-11 (code d'activation). (ordre d'Axionyx
# du 28/11, lot C) : noms et dates coupés sur 2 lignes (Visites « Marc / Roux », Envois : date sur 2 lignes et « Motif »
# collé au bord droit, DE « Siège — Combe- / Aubert ») ; validité du code d'activation coupée (« … 28 nov. 2026, / 09:44 »).
# Sur chaque vue et fiche du back-office, à 1440 et 1024 px, en français et en allemand : aucune cellule courte (nom,
# date, heure, site : 28 caractères au plus, sans bouton ni champ) sur 2 lignes, et la dernière colonne garde 16 px au
# moins avant le bord. Exception nommée : la cellule d'adresse e-mail (`cell-email`), qui se coupe par décision d'Axionyx
# du 03/12 (V2-4, carnet).
RSpec.describe "Tableaux : noms et dates sur une ligne, marge à droite (§7.5)", type: :system do
  # Un MÊME texte (nœud de texte : un nom, une date, un site) coupé sur deux lignes ; une cellule faite de deux blocs
  # voulus (nom puis entreprise, nom puis étiquette) n'est pas une coupure.
  def cells_script = <<~JS
    (() => {
      const out = { wrapped: [], tight: [], overflow: [] };
      document.querySelectorAll("main table.table").forEach((table) => {
        if (table.getBoundingClientRect().width === 0) return;
        // Un tableau hors d'une région défilante ne dépasse jamais sa carte (colonne « Statut » coupée).
        const panel = table.closest(".panel");
        if (panel && !table.closest("[data-scroll-region]") && table.getBoundingClientRect().right > panel.getBoundingClientRect().right + 1)
          out.overflow.push(table.dataset.testid || "table");
        table.querySelectorAll("tbody tr").forEach((tr) => {
          Array.from(tr.cells).forEach((td, i, cells) => {
            if (td.querySelector("button, input, select, textarea, .button")) return;
            // Adresse e-mail (décision d'Axionyx du 03/12, geste du carnet sur 19c9c7af) : elle SE COUPE proprement plutôt
            // que d'élargir le tableau ; ni un nom, ni une date, ni un site. Son débordement reste contrôlé (overflow
            // ci-dessus) et spec/system/visitors_long_email_spec.rb prouve l'adresse entière et le bouton visible.
            if (td.classList.contains("cell-email")) return;
            const walker = document.createTreeWalker(td, NodeFilter.SHOW_TEXT);
            for (let node = walker.nextNode(); node; node = walker.nextNode()) {
              const text = node.textContent.replace(/\s+/g, " ").trim();
              if (!text || text.length > 28) continue;
              const range = document.createRange();
              range.selectNodeContents(node);
              const tops = new Set(Array.from(range.getClientRects()).filter((r) => r.width > 0).map((r) => Math.round(r.top)));
              if (tops.size > 1) out.wrapped.push(text);
            }
            const text = td.innerText.trim();
            if (text && i === cells.length - 1 && parseFloat(getComputedStyle(td).paddingRight) < 16) out.tight.push(text.slice(0, 30));
          });
        });
      });
      return out;
    })()
  JS

  def settle
    expect(page).to have_css("main", wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
  end

  def sweep(width, label, found)
    BackOfficeViews::ALL.each do |route|
      visit "about:blank"
      visit "/app#{route == '/' ? '' : "##{route}"}"
      settle
      record(found, "#{label} #{width} #{route}")
      if %w[/visits /admin/notifications /registry].include?(route)
        page.save_screenshot(Rails.root.join("tmp/recette/captures/tableau_#{label}_#{width}#{route.tr('/', '_')}.png").to_s)
      end
      next unless (prefix = BackOfficeViews::DETAILS[route])

      find("main a[href^='#{prefix}']:not([href$='/new'])", match: :first).click
      settle
      record(found, "#{label} #{width} #{route}/:id")
    end
  end

  def record(found, where)
    m = page.evaluate_script(cells_script)
    found[:wrapped][where] = m["wrapped"] if m["wrapped"].any?
    found[:tight][where] = m["tight"].first(3) if m["tight"].any?
    found[:overflow][where] = m["overflow"] if m["overflow"].any?
  end

  before do
    Seuil::Seeds::Demo.new.run
    # Envois : quelques lignes (la démonstration n'en a pas), dont un échec avec son motif en dernière colonne.
    ActsAsTenant.with_tenant(Tenant.find_by!(slug: "acme")) do
      create(:notification, recipient: "marie.curie@radium.example", status: "sent", sent_at: 1.hour.ago)
      create(:notification, recipient: "lise.meitner@fission.example", status: "failed", error: "Net::SMTPAuthenticationError")
    end
  end

  it "garde noms, dates et heures sur une ligne et une marge à droite, à 1440 et 1024 px, en FR et en DE" do
    found = { wrapped: {}, tight: {}, overflow: {} }
    sign_in_through_ui("b.keller")
    [ [ 1440, 900 ], [ 1024, 768 ] ].each do |width, height|
      page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: width, height: height) }
      sweep(width, "fr", found)
    end
    visit "/app"
    settle
    find("[data-testid='language-select']").select("DE")
    expect(page).to have_css("html[lang='de']", wait: 10)
    settle
    page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 1024, height: 768) }
    sweep(1024, "de", found)
    expect(found[:wrapped]).to eq({})
    expect(found[:tight]).to eq({})
    expect(found[:overflow]).to eq({})
  end

  it "écrit la validité du code d'activation d'une borne sans couper la date de l'heure" do
    sign_in_through_ui("b.keller")
    page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 1024, height: 768) }
    visit "/app" # bornes : sur l'accueil de l'administrateur
    settle
    within("[data-testid='kiosks']") { click_button "Générer un code", match: :first }
    validity = find("[data-testid='activation-code-validity']", match: :first)
    # Espaces insécables dans la date et l'heure : le retour à la ligne ne peut tomber qu'avant la date.
    expect(validity[:innerText]).to match(/\d{1,2}\u00a0\S+\u00a0\d{4},?\u00a0\d\d:\d\d/)
  end
end
