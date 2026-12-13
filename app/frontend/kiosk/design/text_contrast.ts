// Contraste des textes riches mis en couleur, mesuré DANS la tablette simulée (V2 point 15, geste tôt de relecture2 du
// 08/12, M2 ; décision d'Axionyx du 08/12 04h56, même règle que le logo du 04h17) : chaque texte coloré ou surligné est
// comparé au fond RÉEL de la zone où il s'affiche (panneau du gabarit, carte du récapitulatif…), tel que la page le peint.
// Le Studio avertit sous 4,5:1 (« peu lisible sur ce fond ») ; jamais de refus.
import { AA, contrastRatio } from "@/lib/contrast";

// data-testid de la zone → clé du texte du site (onglet « Textes » du Studio).
const ZONES: Record<string, string> = {
  welcome: "welcome",
  farewell: "farewell",
  "waiting-area": "waiting_area",
  instructions: "instructions",
  "badge-instructions": "badge_instructions",
};
const SELECTOR = '[class*="rt-c-"], [class*="rt-hl-"]';

export interface LowContrast {
  key: string;
  ratio: number;
  sample: string;
}
export interface TextContrast {
  present: string[]; // zones affichées à l'écran (mesurées), avertissement à jour pour elles seules
  low: LowContrast[];
  // Bloc « Texte » de l'accueil en gabarit (clé « block:<id> ») : fond RÉEL de sa zone (#rrggbb), pour désactiver dans
  // le Studio les couleurs illisibles ; absent si le fond est une image ou un dégradé.
  grounds?: Record<string, string>;
}

type Rgba = [number, number, number, number];
export function parseColor(css: string): Rgba | null {
  const numbers = css.match(/-?[\d.]+%?/g);
  if (!css.startsWith("rgb") || !numbers || numbers.length < 3) return null;
  const alpha =
    numbers[3] === undefined
      ? 1
      : numbers[3].endsWith("%")
        ? parseFloat(numbers[3]) / 100
        : parseFloat(numbers[3]);
  return [parseFloat(numbers[0]), parseFloat(numbers[1]), parseFloat(numbers[2]), alpha];
}
const hex = ([r, g, b]: Rgba) =>
  `#${[r, g, b]
    .map((v) =>
      Math.round(Math.min(255, Math.max(0, v)))
        .toString(16)
        .padStart(2, "0"),
    )
    .join("")}`;
const blend = (top: Rgba, under: Rgba): Rgba => {
  const a = top[3];
  return [
    top[0] * a + under[0] * (1 - a),
    top[1] * a + under[1] * (1 - a),
    top[2] * a + under[2] * (1 - a),
    1,
  ];
};

// Fond peint derrière `el` : premier ancêtre à fond non transparent (fond translucide composé sur le suivant). Une image ou
// un dégradé en fond : inconnu (null), rien n'est affirmé.
export function backgroundOf(el: Element | null, win: Window = window): Rgba | null {
  for (let node = el; node; node = node.parentElement) {
    const style = win.getComputedStyle(node);
    if (style.backgroundImage && style.backgroundImage !== "none") return null;
    const color = parseColor(style.backgroundColor);
    if (!color || color[3] === 0) continue;
    if (color[3] >= 1) return color;
    const under = backgroundOf(node.parentElement, win) ?? [255, 255, 255, 1];
    return blend(color, under);
  }
  return [255, 255, 255, 1];
}

export function measureTextContrast(root: ParentNode = document, win: Window = window): TextContrast {
  const present = new Set<string>();
  const low = new Map<string, LowContrast>();
  const grounds: Record<string, string> = {};
  const check = (key: string, zone: HTMLElement) =>
    zone.querySelectorAll<HTMLElement>(SELECTOR).forEach((el) => {
      const sample = (el.textContent ?? "").trim();
      const ink = parseColor(win.getComputedStyle(el).color);
      const ground = backgroundOf(el, win);
      if (!sample || !ink || !ground) return;
      const ratio = contrastRatio(hex(blend(ink, ground)), hex(ground));
      const known = low.get(key);
      if (ratio < AA && (!known || ratio < known.ratio))
        low.set(key, { key, ratio, sample: sample.slice(0, 40) });
    });
  root.querySelectorAll<HTMLElement>("[data-testid]").forEach((zone) => {
    const key = ZONES[zone.dataset.testid ?? ""];
    if (!key || !zone.getClientRects().length) return;
    present.add(key);
    check(key, zone);
  });
  root.querySelectorAll<HTMLElement>('[data-block="text"][data-block-id]').forEach((block) => {
    if (!block.getClientRects().length) return;
    const key = `block:${block.dataset.blockId}`;
    present.add(key);
    const ground = backgroundOf(block, win);
    if (ground) grounds[key] = hex(ground);
    check(key, block);
  });
  return { present: [...present].sort(), low: [...low.values()], grounds };
}

// Mesure à chaque changement de la page (part poussée, écran montré, polices chargées), envoyée si elle change.
// `remeasure` : renvoie la mesure même inchangée (onglet « Textes » ouvert après le chargement de la tablette simulée : il
// n'avait pas reçu la première ; réserve du regeste du 08/12 06h23).
export function watchTextContrast(
  send: (value: TextContrast) => void,
  win: Window = window,
): { stop: () => void; remeasure: () => void } {
  let last = "";
  let timer: number | undefined;
  const measure = () => {
    const value = measureTextContrast(win.document, win);
    const json = JSON.stringify(value);
    if (json !== last) {
      last = json;
      send(value);
    }
  };
  const schedule = () => {
    win.clearTimeout(timer);
    timer = win.setTimeout(() => {
      measure();
      timer = win.setTimeout(measure, 500); // transitions de couleur du thème terminées
    }, 150);
  };
  const observer = new MutationObserver(schedule);
  observer.observe(win.document.body, {
    subtree: true,
    childList: true,
    characterData: true,
    attributes: true,
    attributeFilter: ["class", "style"],
  });
  schedule();
  return {
    stop: () => {
      observer.disconnect();
      win.clearTimeout(timer);
    },
    remeasure: () => {
      last = "";
      schedule();
    },
  };
}
