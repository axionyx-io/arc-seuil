// Contraste du logo avec le fond de sa zone : jamais de refus ; la tablette prend, parmi
// le logo et le second logo (fiche du site), celui qui contraste le mieux avec le fond de SA zone (colonne de marque,
// fond clair ou sombre de l'écran) ; sous 3:1, le Studio avertit. Mesure sur le rendu réel : luminance moyenne des pixels
// opaques du fichier (canvas, même origine), luminance du fond calculé de la zone. Fonctions pures testées en Vitest.
export const LOGO_MIN_CONTRAST = 3;

// Luminance relative WCAG d'une composante sRGB 0-255.
const channel = (value: number) => {
  const c = value / 255;
  return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
};
export const rgbLuminance = (r: number, g: number, b: number) =>
  0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);

export function ratio(a: number, b: number): number {
  const [hi, lo] = a > b ? [a, b] : [b, a];
  return (hi + 0.05) / (lo + 0.05);
}

// « rgb(r, g, b) » ou « rgba(r, g, b, a) » (style calculé) → luminance ; null si transparent ou illisible.
export function cssLuminance(color: string): number | null {
  const m = color.match(/rgba?\(\s*([\d.]+)[,\s]+([\d.]+)[,\s]+([\d.]+)(?:\s*[,/]\s*([\d.]+%?))?\s*\)/);
  if (!m) return null;
  const alpha = m[4] === undefined ? 1 : m[4].endsWith("%") ? parseFloat(m[4]) / 100 : parseFloat(m[4]);
  return alpha < 0.5 ? null : rgbLuminance(Number(m[1]), Number(m[2]), Number(m[3]));
}

// Pixels RGBA → luminance moyenne des pixels assez opaques (alpha ≥ 50 %) ; null si l'image est vide.
export function pixelsLuminance(data: ArrayLike<number>): number | null {
  let sum = 0;
  let count = 0;
  for (let i = 0; i + 3 < data.length; i += 4) {
    if (data[i + 3]! < 128) continue;
    sum += rgbLuminance(data[i]!, data[i + 1]!, data[i + 2]!);
    count += 1;
  }
  return count ? sum / count : null;
}

export interface LogoCandidate {
  src: string;
  luminance: number | null;
}
// Le candidat qui contraste le mieux avec le fond ; à égalité ou sans mesure possible, le logo principal (premier).
export function pickLogo(
  candidates: LogoCandidate[],
  background: number,
): { src: string; ratio: number | null } | null {
  let best: { src: string; ratio: number | null } | null = null;
  for (const candidate of candidates) {
    const value = candidate.luminance === null ? null : ratio(candidate.luminance, background);
    if (!best || (value !== null && (best.ratio === null || value > best.ratio + 0.01)))
      best = { src: candidate.src, ratio: value };
  }
  return best;
}

// Fond réel d'un élément : premier ancêtre au fond opaque ; blanc par défaut.
export function backgroundLuminance(el: Element | null): number {
  for (let node = el; node; node = node.parentElement) {
    const value = cssLuminance(getComputedStyle(node).backgroundColor);
    if (value !== null) return value;
  }
  return 1;
}

// Luminance d'un fichier image (même origine) : dessiné en 48×48 ; null si illisible (format, canvas refusé).
export function imageLuminance(src: string): Promise<number | null> {
  return new Promise((resolve) => {
    const image = new Image();
    image.onload = () => {
      try {
        const canvas = document.createElement("canvas");
        canvas.width = canvas.height = 48;
        const context = canvas.getContext("2d");
        if (!context) return resolve(null);
        context.drawImage(image, 0, 0, 48, 48);
        resolve(pixelsLuminance(context.getImageData(0, 0, 48, 48).data));
      } catch {
        resolve(null);
      }
    };
    image.onerror = () => resolve(null);
    image.src = src;
  });
}
