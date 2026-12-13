// Rapport de contraste WCAG 2.1 (même calcul que ColorContrast côté Rails) : le thème du kiosque pose un
// texte blanc sur les couleurs de l'entité, il faut au moins 4,5:1 (CDC §7.5, ADM-06).
export const AA = 4.5;
export const HEX = /^#[0-9a-f]{6}$/i;
function channel(value: number): number {
  return value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
}
export function luminance(hex: string): number {
  const [r, g, b] = [1, 3, 5].map((i) => channel(parseInt(hex.slice(i, i + 2), 16) / 255));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
export function contrastRatio(a: string, b: string): number {
  const [l1, l2] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return Math.round(((l1 + 0.05) / (l2 + 0.05)) * 100) / 100;
}
// Rapport affiché dans la langue de l'interface : « 5,43 » en français et en allemand, « 5.43 »
// en anglais ; deux décimales au plus, aucun séparateur de milliers (un rapport ne dépasse jamais 21).
export function formatRatio(value: number, locale: string): string {
  return new Intl.NumberFormat(locale, { maximumFractionDigits: 2, useGrouping: false }).format(value);
}
export function readableOnWhite(hex: string): boolean {
  return HEX.test(hex) && contrastRatio(hex, "#ffffff") >= AA;
}
// Couleur du texte posé sur une couleur d'entité (bandeau et boutons du kiosque, lien visiteur ; ADR-0027) : blanc ou
// noir, celui des deux qui contraste le plus. Avec le noir pur, le meilleur des deux vaut toujours au moins 4,58:1
// (luminance où les deux s'égalent : (L + 0,05)² = 0,0525), donc l'AA pour TOUTE couleur ; une encre plus claire ne le
// garantit pas (210 couleurs sur 4 096 échouent avec #11161B). Une couleur illisible retombe sur l'accent par défaut.
export const INK = "#000000";
export const DEFAULT_ENTITY = "#1f4e79";
export function entityColor(hex: string | null | undefined): string {
  return hex && HEX.test(hex) ? hex : DEFAULT_ENTITY;
}
export function onColor(hex: string): string {
  return contrastRatio(hex, "#ffffff") >= contrastRatio(hex, INK) ? "#FFFFFF" : INK;
}

// Thème sombre de la tablette : la couleur de marque n'est jamais refusée ; la
// variante la plus proche (même teinte et saturation, luminosité HSL déplacée au plus court) qui atteint l'AA sur la carte
// sombre ET garde un texte lisible. Même calcul que ColorContrast.dark_variant (parité testée sur 4 096 couleurs).
// Carte sombre RÉELLE du kiosque (--surface, backoffice.css) : le contraste se mesure sur ce que voit le visiteur.
export const DARK_CARD = "#2d3035";
export const LIGHT_CARD = "#ffffff";
// Bouton ou contour posé sur une carte : contraste non textuel (WCAG 1.4.11).
export const NON_TEXT = 3;
export function variantOk(hex: string, background: string, min: number): boolean {
  return HEX.test(hex) && contrastRatio(hex, background) >= min && contrastRatio(hex, onColor(hex)) >= AA;
}
export function darkOk(hex: string, background = DARK_CARD): boolean {
  return variantOk(hex, background, AA);
}
export function lightOk(hex: string, background = LIGHT_CARD): boolean {
  return variantOk(hex, background, NON_TEXT);
}
export function toHsl(hex: string): [number, number, number] {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255);
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return [0, 0, l];
  const d = max - min;
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  const h = max === r ? (g - b) / d + (g < b ? 6 : 0) : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return [h / 6, s, l];
}
export function fromHsl(h: number, s: number, l: number): string {
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p = 2 * l - q;
  const channel = (t0: number) => {
    let t = t0;
    if (t < 0) t += 1;
    if (t > 1) t -= 1;
    if (s === 0) return l;
    if (t < 1 / 6) return p + (q - p) * 6 * t;
    if (t < 1 / 2) return q;
    if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
    return p;
  };
  return (
    "#" +
    [h + 1 / 3, h, h - 1 / 3]
      .map((t) =>
        Math.min(255, Math.max(0, Math.round(channel(t) * 255)))
          .toString(16)
          .padStart(2, "0"),
      )
      .join("")
  );
}
// Décisions d'Axionyx (02/12 20h12 et 20h31) : la couleur de marque n'est jamais refusée ; pour chaque usage qui l'exige,
// la variante la plus proche qui atteint le seuil sur ce fond (même calcul que ColorContrast.variant en Ruby).
export function variant(hex: string, background: string, min: number): string | null {
  if (!HEX.test(hex)) return null;
  const [h, s, l] = toHsl(hex.toLowerCase());
  for (let step = 0; step <= 200; step += 1) {
    for (const candidate of [...new Set([l + step / 200, l - step / 200])]) {
      if (candidate < 0 || candidate > 1) continue;
      const color = fromHsl(h, s, candidate);
      if (variantOk(color, background, min)) return color;
    }
  }
  return null;
}
export function darkVariant(hex: string, background = DARK_CARD): string | null {
  return variant(hex, background, AA);
}
export function lightVariant(hex: string, background = LIGHT_CARD): string | null {
  return variant(hex, background, NON_TEXT);
}
