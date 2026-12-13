# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14 (Studio, onglet Parcours), V2-17 (Studio lisible de 1024 à 1440 px).
# Verdict de la remise v4 du guide d'administration (12/12) : à 1181 px (≈ iPad Air en paysage), la colonne de la ligne du
# parcours tombait à 133 px (SVG réduit, texte illisible) et « Enregistrer le brouillon » tenait sur 3 lignes ; la bascule
# en une colonne dépendait de la largeur de l'écran (≤ 1180 px). Mesures : colonne de la ligne, échelle du SVG (largeur
# affichée / largeur du viewBox = 1, texte à sa taille), boutons des barres d'outils sur une ligne, aucun autre sur 3 lignes
# ou plus (lignes comptées sur les boîtes du texte : à 133 px, « Enregistrer le brouillon » passait à 2 puis 3 lignes) ;
# aucun texte de la ligne coupé au bord droit du dessin (à 320-392 px, le détail « la tablette saute cette étape » l'était).
RSpec.describe "Studio : la ligne du parcours reste lisible de 1024 à 1440 px", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:measure_js) do
    <<~JS
      (() => {
        const main = document.querySelector(".journeys__main").getBoundingClientRect().width;
        const svg = document.querySelector(".journeys-line");
        const scale = svg.getBoundingClientRect().width / svg.viewBox.baseVal.width;
        const label = document.querySelector(".journeys-station__label").getBoundingClientRect().height;
        // Lignes d'un bouton = rangées distinctes des boîtes de son texte (jamais une division par l'interligne, « normal »).
        // Boîtes à moins de 8 px de hauteur l'une de l'autre = même ligne (icône, texte en gras de la même rangée).
        const lines = (b) => { const r = document.createRange(); r.selectNodeContents(b);
                               const tops = [...r.getClientRects()].filter((q) => q.width > 0 && q.height > 0).map((q) => q.top).sort((x, y) => x - y);
                               return tops.filter((t, i) => i === 0 || t - tops[i - 1] >= 8).length; };
        // Les cartes de chemin (« Tout visiteur » / étapes / durée) sont des blocs de plusieurs lignes par construction.
        const shown = [...document.querySelectorAll(".studio-work button, .studio-twin__tools button")]
          .filter((b) => b.offsetParent && !b.closest(".journeys-path"));
        // Barres d'outils (Annuler, Rétablir, Enregistrer le brouillon ; outils de la tablette) : une ligne. Tout autre bouton
        // (tuiles d'étapes) : au plus 2 lignes.
        const tall = shown.map((b) => [b.textContent.trim(), lines(b), !!b.closest(".journeys__tools, .studio-twin__tools")])
          .filter(([, n, bar]) => bar ? n > 1 : n > 2);
        // Textes de la ligne (nom, détail, aiguillage) : aucun ne dépasse le bord droit du dessin.
        const edge = svg.getBoundingClientRect().right;
        const clipped = [...svg.querySelectorAll(".journeys-station tspan, .journeys-lane tspan")]
          .filter((s) => s.getBoundingClientRect().width > 0 && s.getBoundingClientRect().right > edge + 0.5)
          .map((s) => s.textContent.trim());
        return { main: Math.round(main), scale: Math.round(scale * 100) / 100, label: Math.round(label), tall, clipped };
      })()
    JS
  end

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "internal", version: 1, active: true, validity_days: 365)
    end
  end

  it "1024, 1180, 1181, 1280, 1366, 1440 px, FR et DE : colonne ≥ 314 px, SVG à l'échelle 1, barres d'outils sur une ligne, aucun texte coupé" do
    sign_in_through_ui("b.keller")
    [ 1024, 1180, 1181, 1280, 1366, 1440 ].each do |width|
      page.current_window.resize_to(width, 900)
      %w[fr de].each do |locale|
        visit "/app?locale=#{locale}#/admin/studio"
        find(".journeys-line .journeys-station__label", match: :first, wait: 15)
        sleep 0.3 # ResizeObserver de la ligne : nouvelle largeur du viewBox
        m = page.evaluate_script(measure_js)
        page.save_screenshot(Rails.root.join("tmp/recette/captures/studio-journeys-#{width}-#{locale}.png").to_s) if locale == "fr"
        # 314 = SVG minimal (280) + marges et bordure du panneau (34) : en dessous, le viewBox est réduit.
        expect([ m["main"] >= 314, m["scale"], m["tall"], m["clipped"] ]).to eq([ true, 1.0, [], [] ]), "#{width} px #{locale} : #{m.inspect}"
        expect(m["label"]).to be >= 14
      end
    end
  end
end
