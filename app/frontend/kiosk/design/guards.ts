// Garde-fous MESURÉS sur le rendu réel de la tablette (V2-17 P4-P5, verdict maquette M1 : « le garde-fou doit mesurer le
// rendu réel », jamais un « vérifié » écrit en dur). Le serveur valide le schéma (KioskLayoutDocument) ; ici on mesure
// ce que le visiteur verrait : un bloc obligatoire coupé, deux blocs qui se chevauchent, une cible trop petite, une image
// déformée, une zone qui déborde. Fonctions pures sur des rectangles (testées en Vitest), plus measure() pour le DOM.

export interface Rect {
  left: number;
  top: number;
  width: number;
  height: number;
}
export interface MeasuredBlock {
  id: string;
  kind: string;
  rect: Rect;
  zone: string;
  targets: Rect[]; // éléments touchables du bloc (boutons, liens)
  image?: { natural: { width: number; height: number }; rect: Rect };
}
export interface MeasuredZone {
  name: string;
  rect: Rect;
  scrollWidth: number;
  scrollHeight: number;
}
export interface Measure {
  screen: Rect;
  blocks: MeasuredBlock[];
  zones: MeasuredZone[];
}
export interface GuardProblem {
  code:
    | "required_missing"
    | "required_clipped"
    | "overlap"
    | "target_small"
    | "image_distorted"
    | "zone_overflow";
  block?: string;
  other?: string;
  zone?: string;
  value?: number;
}

export const REQUIRED_KINDS = ["actions", "language", "privacy_link"];
export const MIN_TARGET = 44;
// Tolérance d'arrondi des mesures (sous-pixels, mise à l'échelle de la tablette simulée).
const EPSILON = 1;
const ASPECT_TOLERANCE = 0.02;

const right = (r: Rect) => r.left + r.width;
const bottom = (r: Rect) => r.top + r.height;
export function inside(inner: Rect, outer: Rect): boolean {
  return (
    inner.left >= outer.left - EPSILON &&
    inner.top >= outer.top - EPSILON &&
    right(inner) <= right(outer) + EPSILON &&
    bottom(inner) <= bottom(outer) + EPSILON
  );
}
export function overlapArea(a: Rect, b: Rect): number {
  const w = Math.min(right(a), right(b)) - Math.max(a.left, b.left);
  const h = Math.min(bottom(a), bottom(b)) - Math.max(a.top, b.top);
  return w > EPSILON && h > EPSILON ? w * h : 0;
}

export function check(measure: Measure, scale = 1): GuardProblem[] {
  const problems: GuardProblem[] = [];
  const visible = measure.blocks.filter((b) => b.rect.width > 0 && b.rect.height > 0);
  for (const kind of REQUIRED_KINDS) {
    const block = visible.find((b) => b.kind === kind);
    if (!block) problems.push({ code: "required_missing", block: kind });
    else if (!inside(block.rect, measure.screen))
      problems.push({ code: "required_clipped", block: block.id });
  }
  for (let i = 0; i < visible.length; i += 1) {
    for (let j = i + 1; j < visible.length; j += 1) {
      if (overlapArea(visible[i].rect, visible[j].rect) > 0)
        problems.push({ code: "overlap", block: visible[i].id, other: visible[j].id });
    }
  }
  for (const block of visible) {
    // Mesures prises sur la tablette mise à l'échelle : ramenées en pixels de la vraie tablette.
    const small = block.targets.find(
      (t) => t.width / scale < MIN_TARGET - EPSILON || t.height / scale < MIN_TARGET - EPSILON,
    );
    if (small)
      problems.push({
        code: "target_small",
        block: block.id,
        value: Math.round(Math.min(small.width, small.height) / scale),
      });
    if (
      block.image &&
      block.image.natural.width > 0 &&
      block.image.natural.height > 0 &&
      block.image.rect.height > 0
    ) {
      const natural = block.image.natural.width / block.image.natural.height;
      const shown = block.image.rect.width / block.image.rect.height;
      if (Math.abs(shown - natural) / natural > ASPECT_TOLERANCE)
        problems.push({ code: "image_distorted", block: block.id });
    }
  }
  for (const zone of measure.zones) {
    if (zone.scrollWidth > zone.rect.width + EPSILON || zone.scrollHeight > zone.rect.height + EPSILON)
      problems.push({ code: "zone_overflow", zone: zone.name });
  }
  return problems;
}

const rectOf = (el: Element): Rect => {
  const r = el.getBoundingClientRect();
  return { left: r.left, top: r.top, width: r.width, height: r.height };
};

// Mesure du DOM rendu de la tablette : [data-kiosk-screen], [data-zone], [data-block][data-kind]. Une image est mesurée
// par son contenu affiché (object-fit: contain garde les proportions : la boîte peut différer, pas l'image).
export function measure(root: ParentNode): Measure | null {
  // Écran de la tablette : [data-kiosk-screen] (mesure d'origine) ou l'accueil en gabarit de KioskFrame.
  const screen = root.querySelector("[data-kiosk-screen], .kiosk-screen--layout");
  if (!screen) return null;
  // KioskFrame : data-block = genre, data-block-id = identifiant ; ancien balisage : data-block = id, data-kind = genre.
  const blocks = [...root.querySelectorAll<HTMLElement>("[data-block]")].map((el) => {
    const img = el.querySelector("img");
    const fit = img ? getComputedStyle(img).objectFit : "";
    return {
      id: el.dataset.blockId ?? el.dataset.block ?? "",
      kind: el.dataset.kind ?? (el.dataset.blockId ? (el.dataset.block ?? "") : ""),
      zone: el.closest<HTMLElement>("[data-zone]")?.dataset.zone ?? "",
      rect: rectOf(el),
      targets: [...el.querySelectorAll("button, a[href], [role=button]")].map(rectOf),
      image:
        img && img.naturalWidth && fit !== "contain" && fit !== "cover"
          ? { natural: { width: img.naturalWidth, height: img.naturalHeight }, rect: rectOf(img) }
          : undefined,
    };
  });
  const zones = [...root.querySelectorAll<HTMLElement>("[data-zone]")].map((el) => ({
    name: el.dataset.zone ?? "",
    rect: rectOf(el),
    scrollWidth: el.scrollWidth,
    scrollHeight: el.scrollHeight,
  }));
  return { screen: rectOf(screen), blocks, zones };
}
