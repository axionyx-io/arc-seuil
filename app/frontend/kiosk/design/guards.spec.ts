// Exigences couvertes : V2-17 P4-P5 (garde-fous mesurés sur le rendu : bloc obligatoire coupé, chevauchement, cible
// < 44 px, image déformée, zone qui déborde), verdict maquette Studio B2 et M1 (le garde-fou mesure le rendu réel).
import { describe, expect, it } from "vitest";
import { check, type Measure, type MeasuredBlock } from "./guards";

const rect = (left: number, top: number, width: number, height: number) => ({ left, top, width, height });
const block = (
  id: string,
  kind: string,
  r: ReturnType<typeof rect>,
  extra: Partial<MeasuredBlock> = {},
): MeasuredBlock => ({
  id,
  kind,
  rect: r,
  zone: "main",
  targets: [],
  ...extra,
});
const tablet = (blocks: MeasuredBlock[], zones: Measure["zones"] = []): Measure => ({
  screen: rect(0, 0, 1024, 768),
  blocks,
  zones,
});
const ok = () => [
  block("actions", "actions", rect(400, 200, 560, 300), { targets: [rect(420, 220, 520, 60)] }),
  block("language", "language", rect(20, 600, 300, 60), { targets: [rect(20, 600, 90, 48)] }),
  block("privacy", "privacy_link", rect(800, 720, 200, 44), { targets: [rect(800, 720, 200, 44)] }),
];

describe("garde-fous mesurés sur le rendu de la tablette", () => {
  it("rendu sain : aucun problème", () => {
    expect(check(tablet(ok()))).toEqual([]);
  });

  it("B2 : actions poussées hors de la tablette par des images en portrait → coupées, jamais « vérifié »", () => {
    const blocks = ok();
    blocks[0] = block("actions", "actions", rect(330, 620, 400, 300));
    expect(check(tablet(blocks))).toEqual([{ code: "required_clipped", block: "actions" }]);
  });

  it("bloc obligatoire absent ou masqué (largeur nulle)", () => {
    const blocks = ok();
    blocks[1] = block("language", "language", rect(0, 0, 0, 0));
    expect(check(tablet(blocks))).toEqual([{ code: "required_missing", block: "language" }]);
  });

  it("deux blocs qui se chevauchent ; un contact bord à bord n'en est pas un", () => {
    const touching = [...ok(), block("logo", "logo", rect(400, 100, 200, 100))];
    expect(check(tablet(touching))).toEqual([]);
    const overlapping = [...ok(), block("logo", "logo", rect(400, 100, 200, 140))];
    expect(check(tablet(overlapping))).toEqual([{ code: "overlap", block: "actions", other: "logo" }]);
  });

  it("cible < 44 px, mesurée en pixels de la vraie tablette malgré la mise à l'échelle", () => {
    const scaled = ok().map((b) => ({
      ...b,
      targets: b.targets.map((t) => ({ ...t, width: t.width * 0.5, height: t.height * 0.5 })),
    }));
    expect(check(tablet(scaled), 0.5)).toEqual([]);
    const blocks = ok();
    blocks[1].targets = [rect(20, 600, 90, 40)];
    expect(check(tablet(blocks))).toEqual([{ code: "target_small", block: "language", value: 40 }]);
  });

  it("image déformée (16:9 affichée en 4:3) ; proportions gardées acceptées", () => {
    const image = (w: number, h: number) =>
      block("hero", "image", rect(20, 20, 300, 160), {
        image: { natural: { width: 1600, height: 900 }, rect: rect(20, 20, w, h) },
      });
    expect(check(tablet([...ok(), image(288, 162)]))).toEqual([]);
    expect(check(tablet([...ok(), image(300, 225)]))).toEqual([{ code: "image_distorted", block: "hero" }]);
  });

  it("zone dont le contenu déborde (texte allemand long)", () => {
    const zones = [{ name: "aside", rect: rect(0, 0, 320, 768), scrollWidth: 320, scrollHeight: 910 }];
    expect(check(tablet(ok(), zones))).toEqual([{ code: "zone_overflow", zone: "aside" }]);
  });
});
