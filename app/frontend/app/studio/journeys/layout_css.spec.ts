import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

// Exigences couvertes : V2-14 (Studio, onglet Parcours), V2-17 (Studio de 1024 à 1440 px). Verdict de la remise v4 du guide
// d'administration (12/12) : la mise en page en deux colonnes de l'onglet Parcours dépendait de la largeur de l'ÉCRAN
// (@media ≤ 1180 px) ; de 1181 à ≈ 1360 px la colonne de la ligne tombait à 133-318 px et le SVG de la ligne était
// réduit (texte ≈ 3 px à l'impression). Règle : deux colonnes seulement selon la place de TRAVAIL (requête de conteneur
// sur .studio-work), et la colonne de la ligne jamais plus étroite que le SVG à sa taille réelle + marges du panneau.
const css = readFileSync(resolve(__dirname, "../../../../assets/stylesheets/backoffice.css"), "utf8");
const line = readFileSync(resolve(__dirname, "JourneyLine.vue"), "utf8");

const px = (s: string) => Number(/(\d+)px/.exec(s)?.[1] ?? NaN);

describe("Studio, onglet Parcours : colonnes selon la place de travail", () => {
  it("aucune requête sur la largeur d'écran ne règle les colonnes de .journeys", () => {
    const media = [...css.matchAll(/@media[^{]*\{([^{}]*\{[^{}]*\}\s*)+\}/g)].map((m) => m[0]);
    expect(media.filter((m) => /\.journeys\s*\{[^}]*grid-template-columns/.test(m))).toEqual([]);
  });

  it("par défaut une colonne ; deux colonnes sous @container avec une colonne de ligne ≥ SVG + panneau", () => {
    expect(css).toMatch(/body\.app \.journeys \{[^}]*grid-template-columns: minmax\(0, 1fr\);/);
    const m =
      /@container \(min-width: (\d+)px\) \{ body\.app \.journeys \{ grid-template-columns: minmax\((\d+)px, 1fr\) minmax\((\d+)px, (\d+)px\); \} \}/.exec(
        css,
      );
    expect(m, "règle à deux colonnes sous @container").not.toBeNull();
    const [threshold, mainMin, sideMin] = m!.slice(1).map(Number);
    // Largeur minimale du SVG (JourneyLine.vue : Math.max(N, largeur mesurée)) : en dessous, le viewBox est réduit.
    const svgMin = Number(/Math\.max\((\d+), Math\.round\(entry\.contentRect\.width\)\)/.exec(line)?.[1]);
    const panel = /body\.app \.panel \{[^}]*padding: (\d+)px/.exec(css);
    const chrome = 2 * px(panel![0].split("padding:")[1]) + 2; // marges + bordure du panneau
    expect(mainMin).toBeGreaterThanOrEqual(svgMin + chrome);
    // Le seuil laisse à la ligne et à la colonne latérale leur largeur minimale (écart 16 px).
    expect(threshold).toBeGreaterThanOrEqual(mainMin + 16 + sideMin);
  });

  it("le conteneur interrogé est bien la zone de travail du Studio", () => {
    expect(css).toMatch(/body\.app \.studio-work \{[^}]*container-type: inline-size;/);
  });
});
