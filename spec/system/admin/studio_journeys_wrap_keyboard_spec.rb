# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14 (Studio, onglet Parcours), V2-17 (Studio sur iPad), ADM-04, CDC §7.5 (clavier).
# Revue de 94110ffe par le contrôleur (12/12) : (a) un NOM de station long (aiguillage sur un champ personnalisé au long
# libellé) restait coupé au bord du dessin à 320 px de colonne ; (b) ajout AU CLAVIER en une colonne : le défilement
# compensé (pensé pour le doigt) passait après le focus et pouvait sortir de l'écran la station focalisée, insérée au
# milieu d'un long parcours ; (c) les lignes de suite des tspan commençaient par une espace. Revue de d56c733f : un mot seul
# plus large que la colonne restait rogné ; la station focalisée pouvait finir sous la barre du haut, collée.
RSpec.describe "Studio : noms longs passés à la ligne, ajout au clavier visible", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:compound) { "Fahrzeugzulassungsbescheinigungsnummernschild" }
  let(:long_label) { "Êtes-vous accompagné d'une personne de votre entreprise pendant toute la durée de l'intervention" }
  let(:texts_js) do
    <<~JS
      (() => {
        const svg = document.querySelector(".journeys-line");
        const edge = svg.getBoundingClientRect().right;
        const spans = [...svg.querySelectorAll(".journeys-station tspan, .journeys-lane tspan")].filter((s) => s.getBoundingClientRect().width > 0);
        return {
          main: Math.round(document.querySelector(".journeys__main").getBoundingClientRect().width),
          clipped: spans.filter((s) => s.getBoundingClientRect().right > edge + 0.5).map((s) => s.textContent),
          leading: spans.filter((s) => /^\\s/.test(s.textContent)).map((s) => s.textContent),
          branchNameLines: [...svg.querySelectorAll(".journeys-station--branch .journeys-station__label")].length,
          hyphenated: [...svg.querySelectorAll(".journeys-station--branch .journeys-station__label")].filter((s) => /-\s?$/.test(s.textContent)).length,
          shortPieces: [...svg.querySelectorAll(".journeys-station--branch .journeys-station__label")].map((s) => s.textContent.trim().replace(/-$/, "")).filter((t) => t.length > 0 && t.length < 3),
        };
      })()
    JS
  end

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:form_field, visitor_type: VisitorType.find_by!(key: "contractor"), key: "accompagne", kind: "boolean",
                          label_i18n: { "fr" => long_label, "de" => "Begleitet", "en" => "Accompanied" })
      # Un seul mot plus large que la colonne (mot composé allemand) : coupé au caractère avec trait d'union.
      create(:form_field, visitor_type: VisitorType.find_by!(key: "delivery"), key: "plaque", kind: "boolean",
                          label_i18n: { "fr" => compound, "de" => compound, "en" => "Plate" })
    end
  end

  [ 1280, 1366 ].each do |width|
    it "#{width} px (colonne de 320 px) : le nom long de l'aiguillage passe à la ligne, aucun texte coupé ni espace de tête" do
      sign_in_through_ui("b.keller")
      page.current_window.resize_to(width, 900)
      open_studio_journey("Intervenant")
      add_journey_step("Aiguillage (selon une réponse)")
      expect(page).to have_css(".journeys-station--branch")
      sleep 0.3 # ResizeObserver et mesure après document.fonts.ready
      m = page.evaluate_script(texts_js)
      page.save_screenshot(Rails.root.join("tmp/recette/captures/studio-branch-long-#{width}.png").to_s)
      expect(m["main"]).to eq(320)
      expect([ m["clipped"], m["leading"] ]).to eq([ [], [] ]), m.inspect
      expect(m["branchNameLines"]).to be >= 2 # le nom a bien été passé à la ligne, pas raccourci
    end
  end

  it "1280 px : un mot seul plus large que la colonne est coupé au caractère avec trait d'union, jamais rogné" do
    sign_in_through_ui("b.keller")
    page.current_window.resize_to(1280, 900)
    open_studio_journey("Livreur")
    add_journey_step("Aiguillage (selon une réponse)")
    expect(page).to have_css(".journeys-station--branch")
    sleep 0.3
    m = page.evaluate_script(texts_js)
    page.save_screenshot(Rails.root.join("tmp/recette/captures/studio-branch-compound-1280.png").to_s)
    expect([ m["main"], m["clipped"], m["leading"] ]).to eq([ 320, [], [] ]), m.inspect
    expect(m["hyphenated"]).to be >= 1
    # Réel de la revue de code sur 191948c7 : « …nschi-ld », deux lettres seules ; aucun morceau de moins de 3 lettres.
    expect(m["shortPieces"]).to eq([]), m.inspect
  end

  it "1024 px (une colonne) : ajout au clavier au milieu d'un long parcours, la nouvelle station focalisée reste à l'écran" do
    sign_in_through_ui("b.keller")
    page.current_window.resize_to(1024, 768)
    open_studio_journey("Intervenant")
    # Parcours allongé (une station de plus que le défaut) puis station du haut choisie : l'insertion se fait au milieu.
    add_journey_step("Photo")
    choose_station("Hôte")
    tile = find("[data-testid='journey-palette'] button", text: "Consignes ou vidéo de sécurité")
    page.execute_script("arguments[0].scrollIntoView({ block: 'end' })", tile) # palette en bas de l'écran, « Hôte » au-dessus
    tile.send_keys(:enter)
    expect(page).to have_css("[data-testid='journey-line'] [role='treeitem'][aria-label^='Consignes']")
    sleep 0.2
    state = page.evaluate_script(<<~JS)
      (() => {
        const el = document.activeElement;
        const r = el.getBoundingClientRect();
        // Ce qui est collé en haut (barre du haut, bandeau de démonstration) : la station doit finir entièrement dessous.
        const stuck = Math.max(0, ...[...document.querySelectorAll("body.app .topbar, .seuil-demo-banner")]
          .filter((e) => ["sticky", "fixed"].includes(getComputedStyle(e).position)).map((e) => e.getBoundingClientRect().bottom));
        return { label: el.getAttribute("aria-label"), top: Math.round(r.top), bottom: Math.round(r.bottom), height: innerHeight, stuck: Math.round(stuck) };
      })()
    JS
    expect(state["label"]).to start_with("Consignes")
    expect(state["top"] >= state["stuck"] && state["bottom"] <= state["height"]).to be(true), state.inspect
  end
end
