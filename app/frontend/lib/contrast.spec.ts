import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

// Exigences couvertes : CDC §7.5 (contraste WCAG 2.1 AA), ADR-0027. Contraste CALCULÉ de chaque paire de jetons
// employée pour du texte, dans les deux thèmes du back-office (app/assets/stylesheets/backoffice.css), et cohérence des
// deux définitions du thème sombre (choix explicite et préférence du système).
const css = readFileSync(resolve(__dirname, "../../assets/stylesheets/backoffice.css"), "utf8");

function block(selector: string, from = 0): Record<string, string> {
  const start = css.indexOf(selector, from);
  if (start < 0) throw new Error(`bloc ${selector} introuvable`);
  const body = css.slice(css.indexOf("{", start) + 1, css.indexOf("}", start));
  return Object.fromEntries([...body.matchAll(/--([\w-]+)\s*:\s*([^;]+);/g)].map((m) => [m[1], m[2].trim()]));
}
const LIGHT = block("body.app, body.kiosk, body.guest {");
const DARK = { ...LIGHT, ...block('html[data-theme="dark"] :is(body.app, body.kiosk, body.guest) {') };
const SYSTEM_DARK = {
  ...LIGHT,
  ...block('html:not([data-theme="light"]) :is(body.app, body.kiosk, body.guest) {'),
};

type RGBA = [number, number, number, number];
function parse(color: string): RGBA {
  const hex = /^#([0-9a-f]{6})$/i.exec(color);
  if (hex) return [0, 2, 4].map((k) => parseInt(hex[1].slice(k, k + 2), 16)).concat(1) as RGBA;
  const rgb = /^rgba?\(([^)]+)\)$/.exec(color);
  if (rgb) {
    const p = rgb[1].split(",").map((x) => Number(x.trim()));
    return [p[0], p[1], p[2], p[3] ?? 1];
  }
  throw new Error(`couleur illisible : ${color}`);
}
const over = (fg: RGBA, bg: RGBA): RGBA =>
  [0, 1, 2].map((k) => fg[k] * fg[3] + bg[k] * (1 - fg[3])).concat(1) as RGBA;
function luminance(c: RGBA): number {
  const lin = (v: number) => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * lin(c[0]) + 0.7152 * lin(c[1]) + 0.0722 * lin(c[2]);
}
export function contrast(fg: string, bg: string, under = "#000000"): number {
  const back = over(parse(bg), parse(under));
  const front = over(parse(fg), back);
  const [hi, lo] = [luminance(front), luminance(back)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

// Paires [encre, fond] employées pour du TEXTE ; un fond translucide (-bg) est composé sur la surface.
const TEXT_PAIRS: [string, string][] = [
  ["text", "bg"],
  ["text", "surface"],
  ["text", "surface-2"],
  ["text", "slate"],
  ["title", "bg"],
  ["title", "surface"],
  ["title", "slate"],
  ["muted", "bg"],
  ["muted", "surface"],
  ["muted", "slate"],
  ["muted", "surface-2"],
  ["on-accent", "accent"],
  ["on-accent", "accent-hover"],
  ["on-alert-solid", "alert-solid"],
  ["on-ok-solid", "ok-solid"],
  ["on-maybe-solid", "maybe-solid"],
  ["alert-ink", "surface"],
  ["alert-ink", "bg"],
  ["ok-ink", "surface"],
  ["ok-ink", "bg"],
  ["maybe-ink", "surface"],
  ["maybe-ink", "bg"],
  ["text", "alert-bg"],
  ["text", "ok-bg"],
  ["text", "maybe-bg"],
  // Bouton principal franc (refonte visuelle du 27/11, relecture Axionyx 22h02) : même jeton partout, les deux thèmes.
  ["on-cta", "cta"],
  ["on-cta", "cta-hover"],
];
// Éléments non textuels (bordures des badges, icônes d'état, contour de focus) : ≥ 3:1 (WCAG 1.4.11).
const UI_PAIRS: [string, string][] = [
  ["ok", "surface"],
  ["maybe", "surface"],
  ["alert", "surface"],
  ["focus", "bg"],
  ["focus", "surface"],
  ["accent", "surface"],
  ["cta", "surface"],
  ["cta", "bg"],
];

describe.each([
  ["clair", LIGHT],
  ["sombre", DARK],
] as const)("contraste du thème %s (WCAG 2.1 AA)", (_name, theme) => {
  it.each(TEXT_PAIRS)("texte %s sur %s ≥ 4,5:1", (fg, bg) => {
    const ratio = contrast(theme[fg], theme[bg], theme.surface);
    expect(ratio, `${fg} ${theme[fg]} sur ${bg} ${theme[bg]} = ${ratio.toFixed(2)}`).toBeGreaterThanOrEqual(
      4.5,
    );
  });
  it.each(UI_PAIRS)("élément %s sur %s ≥ 3:1", (fg, bg) => {
    const ratio = contrast(theme[fg], theme[bg], theme.surface);
    expect(ratio, `${fg} ${theme[fg]} sur ${bg} ${theme[bg]} = ${ratio.toFixed(2)}`).toBeGreaterThanOrEqual(
      3,
    );
  });
});

describe("thème sombre", () => {
  it("est identique qu'il soit choisi ou demandé par le système", () => {
    expect(SYSTEM_DARK).toEqual(DARK);
  });
});

// Couleur d'entité au kiosque et sur le lien (ADR-0027, étape 3) : le texte posé dessus est blanc ou encre, au mieux
// des deux. Balayage de l'espace des couleurs par pas de 17 (16 valeurs par canal, 4 096 couleurs) : le meilleur des
// deux contrastes atteint toujours l'AA (4,5:1).
import { AA, contrastRatio, entityColor, INK, onColor } from "./contrast";
describe("texte sur la couleur de l'entité (onColor)", () => {
  it("atteint l'AA pour toute couleur, en choisissant blanc ou encre", () => {
    const steps = Array.from({ length: 16 }, (_, i) => (i * 17).toString(16).padStart(2, "0"));
    const failures: string[] = [];
    for (const r of steps)
      for (const g of steps)
        for (const b of steps) {
          const color = `#${r}${g}${b}`;
          if (contrastRatio(color, onColor(color)) < AA) failures.push(color);
        }
    expect(failures).toEqual([]);
  });
  it("garde le blanc sur les couleurs de démonstration et prend l'encre sur un jaune", () => {
    expect(onColor("#1f4e79")).toBe("#FFFFFF");
    expect(onColor("#2e7d32")).toBe("#FFFFFF");
    expect(onColor("#f2a900")).toBe(INK);
    expect(entityColor("rouge")).toBe("#1f4e79");
  });
});
