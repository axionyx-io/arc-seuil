# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : §7.5-a, §7.5-f (back-office responsive, cibles tactiles ; WCAG 2.5.8), ADM-03.
# (ordre d'Axionyx du 28/11, lot C : cibles tactiles des fiches de détail et polices de 13 px jamais mesurées ; la spec
# des listes, back_office_touch_targets_spec.rb, ne couvre que les listes à 390 px). Au téléphone (390 px) et à la
# tablette en portrait (768 px), sur chaque FICHE du back-office, ouverte comme un utilisateur l'ouvre : visite, site,
# type de visiteur, règlement, paramètres de l'entité, rôle (formulaire d'édition ouvert), utilisateurs (rôles attribués,
# annuaire), colis (panneau de remise ouvert), bornes (accueil de l'administrateur), visiteurs :
# - chaque bouton, lien, liste déroulante, champ et case (sa ligne cliquable) fait au moins 44 px de haut ; seuls les
#   liens au fil d'une phrase sont exclus (WCAG 2.5.8, comme la spec des listes) ;
# - chaque texte visible est écrit en 14 px au moins (règle du dépôt plus stricte que 13 px : backoffice.css relève
#   les petits textes à 16 px au téléphone par --fs-floor ; 14 px est le plancher de la recette du 28/11).
RSpec.describe "Fiches du back-office : cibles de 44 px et texte de 14 px (390 et 768 px)", type: :system do
  let(:min_target) { 44 }
  let(:min_font) { 14 }

  # Mesure du DOM : contrôles trop bas et textes trop petits, dans <main> et dans un panneau ouvert ([role=dialog]).
  let(:measure_js) do
    <<~JS
      (([minTarget, minFont]) => {
        const scope = "main, [role=dialog]";
        const shown = (el) => el.getClientRects().length > 0 && getComputedStyle(el).visibility !== "hidden" && !el.closest("[aria-hidden=true], [inert]");
        const label = (el) => (el.getAttribute("aria-label") || el.textContent || el.name || el.id || "").trim().replace(/\\s+/g, " ").slice(0, 40);
        const controls = [...document.querySelectorAll(scope)].flatMap((root) => [...root.querySelectorAll(
          "a[href], button, select, textarea, input:not([type=hidden]), summary, [role=button], [role=tab], [role=switch]")]);
        const small = [];
        for (const el of new Set(controls)) {
          if (!shown(el) || el.closest("p, li.plain-text")) continue;
          // Case à cocher ou bouton radio : la cible est sa ligne (étiquette), comme au doigt. Champ fichier (FileInput) :
          // la cible est le bouton peint qui le suit, le champ natif n'est que masqué.
          const target = ["checkbox", "radio"].includes(el.type) ? (el.closest("label") || el)
            : el.matches(".file-input__native") ? (el.parentElement.querySelector(".file-input__button") || el) : el;
          const h = Math.round(target.getBoundingClientRect().height);
          if (h > 0 && h < minTarget) small.push(`${el.tagName.toLowerCase()}${el.type ? "[" + el.type + "]" : ""} « ${label(el)} » ${h} px`);
        }
        const tiny = new Map();
        for (const root of document.querySelectorAll(scope)) {
          const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
          for (let n = walker.nextNode(); n; n = walker.nextNode()) {
            const el = n.parentElement;
            if (!n.textContent.trim() || !el || !shown(el)) continue;
            const r = el.getBoundingClientRect();
            if (r.width <= 1 || r.height <= 1) continue; // texte réservé aux lecteurs d'écran (sr-only)
            const size = parseFloat(getComputedStyle(el).fontSize);
            if (size < minFont) {
              const key = `${el.tagName.toLowerCase()}${el.className ? "." + String(el.className).trim().split(/\\s+/).join(".") : ""} ${size} px`;
              if (!tiny.has(key)) tiny.set(key, `${key} « ${n.textContent.trim().replace(/\\s+/g, " ").slice(0, 30)} »`);
            }
          }
        }
        return { small: [...new Set(small)], tiny: [...tiny.values()] };
      })
    JS
  end

  before do
    Seuil::Seeds::Demo.new.run
    acme = Tenant.find_by!(slug: "acme")
    ActsAsTenant.with_tenant(acme) do
      create(:role, tenant: acme, key: "accueil_renfort", permissions: [ Seuil::Permissions::VISITS_READ_OWN ])
      create(:parcel, site: Site.find_by!(name: "Acme SA — siège"), recipient_user: User.find_by!(login: "d.favre"), carrier: "Poste")
    end
  end

  def settle
    expect(page).to have_css("main", wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
  end

  def measure
    settle
    page.evaluate_script("#{measure_js}(#{[ min_target, min_font ].to_json})")
  end

  def open_from_list(list, prefix)
    visit "/app##{list}"
    find("main a[href^='#{prefix}']:not([href$='/new'])", match: :first, wait: 15).click
    expect(page).to have_current_path(/#{Regexp.escape(prefix)}(?!new)/, url: true)
  end

  # Fiches, ouvertes comme un utilisateur les ouvre : [nom, bloc qui ouvre la fiche].
  def fiches
    {
      "fiche visite" => -> { open_from_list("/visits", "#/visits/") },
      "fiche site (bornes, clés, thème)" => -> { open_from_list("/admin/sites", "#/admin/sites/") },
      "fiche type de visiteur" => -> { open_from_list("/admin/visitor_types", "#/admin/visitor_types/") },
      "fiche règlement" => -> { open_from_list("/admin/policies", "#/admin/policies/") },
      "paramètres de l'entité" => -> { visit "/app#/admin/tenant" },
      "rôle en édition et utilisateurs" => lambda {
        visit "/app#/admin/roles"
        within("tr[data-role='accueil_renfort']", wait: 15) { click_button "Modifier" }
        expect(page).to have_css("[data-testid='role-form'] h3", text: "Modifier le rôle", wait: 10)
      },
      "annuaire (utilisateurs)" => -> { visit "/app#/admin/directory" },
      "colis : panneau de remise" => lambda {
        visit "/app#/parcels"
        click_button "Remettre", match: :first, wait: 15
        expect(page).to have_css("[data-testid='parcel-hand-over']", wait: 10)
      },
      "bornes (accueil de l'administrateur)" => -> { visit "/app" },
      "visiteurs" => -> { visit "/app#/visitors" }
    }
  end

  { "téléphone 390 px" => :mobile, "tablette portrait 768 px" => :tablet_portrait_768 }.each do |device, driver|
    it "aucune cible sous 44 px ni texte sous 14 px sur les fiches (#{device})" do
      driven_by driver
      FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
      sign_in_through_ui("b.keller")
      settle
      found = fiches.each_with_index.to_h do |(name, open), i|
        open.call
        result = measure
        # Captures relues à l'œil (tmp/recette/captures, non versionné), une par fiche et par largeur.
        page.save_screenshot(Rails.root.join("tmp/recette/captures/fiches_#{driver}_#{format('%02d', i + 1)}.png").to_s, full: true)
        [ name, result ]
      end
      report = found.transform_values { |r| r.reject { |_, list| list.empty? } }.reject { |_, r| r.empty? }
      expect(report).to eq({}), "écarts (#{device}) :\n#{report.map { |n, r| "#{n}\n  #{r.values.flatten.join("\n  ")}" }.join("\n")}"
      expect(found.size).to eq(10)
    end
  end
end
