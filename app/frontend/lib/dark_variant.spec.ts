// Exigences couvertes : décision d'Axionyx du 02/12 20h12 (couleur de marque jamais refusée en thème sombre ; variante
// la plus proche ≥ 4,5:1 sur la carte sombre réelle #2d3035) ; parité avec ColorContrast.dark_variant (Ruby).
import { createHash } from "node:crypto";
import { describe, expect, it } from "vitest";
import { DARK_CARD, contrastRatio, darkOk, darkVariant, lightVariant, onColor } from "./contrast";

// Valeurs calculées par ColorContrast.dark_variant (bin/rails runner, 02/12) : le même calcul des deux côtés.
const RUBY = {
  "#1a56a0": "#5d99e5",
  "#1f6f78": "#2ea5b3",
  "#101010": "#979797",
  "#ffee88": "#ffee88",
  "#1f4e79": "#5e9cd6",
  "#7a1f1f": "#dd7b7b",
};
const RUBY_DIGEST_4096 = "901f48fe66922806";

describe("variante sombre de la couleur d'entité", () => {
  it("#1A56A0 : éclaircie en #5d99e5, ≥ 4,5:1 sur la carte sombre, texte lisible dessus", () => {
    expect(contrastRatio("#1a56a0", DARK_CARD)).toBeLessThan(4.5);
    const variant = darkVariant("#1A56A0");
    expect(variant).toBe("#5d99e5");
    expect(contrastRatio(variant!, DARK_CARD)).toBeGreaterThanOrEqual(4.5);
    expect(contrastRatio(variant!, onColor(variant!))).toBeGreaterThanOrEqual(4.5);
    expect(darkOk("#101010")).toBe(false);
  });

  it("même résultat que Ruby sur l'échantillon et sur les 4 096 couleurs (empreinte)", () => {
    for (const [color, expected] of Object.entries(RUBY)) expect(darkVariant(color)).toBe(expected);
    const steps = Array.from({ length: 16 }, (_, v) => (v * 17).toString(16).padStart(2, "0"));
    const all = steps.flatMap((r) => steps.flatMap((g) => steps.map((b) => `#${r}${g}${b}`)));
    const joined = all.map((c) => darkVariant(c) ?? "").join(",");
    expect(createHash("sha256").update(joined).digest("hex").slice(0, 16)).toBe(RUBY_DIGEST_4096);
  });

  // Décision du 02/12 20h31 : en clair non plus, la couleur de marque n'est jamais refusée.
  it("thème clair : #ffd100, #f2a900, #ff8200 gardées, variante du bouton = Ruby ; empreinte 4 096 identique", () => {
    expect([lightVariant("#ffd100"), lightVariant("#f2a900"), lightVariant("#ff8200")]).toEqual([
      "#b09000",
      "#c48900",
      "#e67500",
    ]);
    for (const v of ["#b09000", "#c48900", "#e67500"])
      expect(contrastRatio(v, "#ffffff")).toBeGreaterThanOrEqual(3);
    const steps = Array.from({ length: 16 }, (_, v) => (v * 17).toString(16).padStart(2, "0"));
    const all = steps.flatMap((r) => steps.flatMap((g) => steps.map((b) => `#${r}${g}${b}`)));
    const joined = all.map((c) => lightVariant(c) ?? "").join(",");
    expect(createHash("sha256").update(joined).digest("hex").slice(0, 16)).toBe("7247d1a4f337352f");
  });
});
