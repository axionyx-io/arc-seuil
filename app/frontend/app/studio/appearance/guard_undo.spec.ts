// Exigences couvertes : V2-17 point 17 P5 (revue ar-M1) : un déplacement qui fait sortir un obligatoire de l'écran ou
// passer une cible sous 44 px est annulé ; jugé sur le rendu qui le montre seulement.
import { describe, expect, it } from "vitest";
import { check, type Measure } from "@/kiosk/design/guards";
import { judge, problemKey } from "./guard_undo";

const before = { aside: ["logo", "title", "language"], main: ["actions"], footer: ["site_name", "privacy"] };
const after = { aside: ["logo", "title", "language"], main: [], footer: ["actions", "site_name", "privacy"] };
const rect = (left: number, top: number, width: number, height: number) => ({ left, top, width, height });

// Rendu mesuré : boutons d'arrivée tombés sous le bord de la tablette (768 px) une fois dans le pied.
const pushedOut: Measure = {
  screen: rect(0, 0, 1024, 768),
  zones: [],
  blocks: [
    {
      id: "actions",
      kind: "actions",
      zone: "footer",
      rect: rect(300, 740, 600, 300),
      targets: [rect(320, 760, 560, 60)],
    },
    {
      id: "language",
      kind: "language",
      zone: "aside",
      rect: rect(20, 600, 300, 60),
      targets: [rect(20, 600, 90, 48)],
    },
    {
      id: "privacy",
      kind: "privacy_link",
      zone: "footer",
      rect: rect(20, 700, 200, 44),
      targets: [rect(20, 700, 200, 44)],
    },
  ],
};

describe("annulation automatique d'un déplacement (garde-fous mesurés)", () => {
  it("guards.check : obligatoire poussé hors de l'écran → required_clipped ; bouton de 30 px → target_small", () => {
    expect(check(pushedOut)).toEqual([{ code: "required_clipped", block: "actions" }]);
    const small: Measure = {
      ...pushedOut,
      blocks: pushedOut.blocks.map((b) =>
        b.id === "actions" ? { ...b, rect: rect(300, 200, 600, 300), targets: [rect(320, 220, 560, 30)] } : b,
      ),
    };
    expect(check(small)).toEqual([{ code: "target_small", block: "actions", value: 30 }]);
  });

  it("nouveau problème bloquant sur le rendu du déplacement → annulé", () => {
    expect(
      judge(check(pushedOut), { zones: after, render: 3 }, { zones: after, render: 3 }, new Set()).verdict,
    ).toBe("undo");
  });

  it("rapport d'un rendu antérieur (disposition d'avant) → attendre, ni jugé ni pris pour base", () => {
    expect(
      judge(check(pushedOut), { zones: before, render: 3 }, { zones: after, render: 3 }, new Set()).verdict,
    ).toBe("wait");
  });

  it("ar-M1 bis : rapport d'un rendu ANCIEN, même disposition mais densité différente → ignoré (wait), jamais jugé", () => {
    // Rendu n°2 (densité 0) : boutons coupés ; le déplacement attend le rendu n°3 (densité resserrée) : pas de verdict.
    expect(
      judge(check(pushedOut), { zones: after, render: 2 }, { zones: after, render: 3 }, new Set()).verdict,
    ).toBe("wait");
    expect(judge([], { zones: after, render: 3 }, { zones: after, render: 3 }, new Set()).verdict).toBe(
      "keep",
    );
  });

  it("problème déjà là avant le déplacement → gardé ; problème non bloquant (chevauchement) → gardé", () => {
    const baseline = new Set(check(pushedOut).map(problemKey));
    expect(
      judge(check(pushedOut), { zones: after, render: 4 }, { zones: after, render: 3 }, baseline).verdict,
    ).toBe("keep");
    expect(
      judge(
        [{ code: "overlap", block: "logo" }],
        { zones: after, render: 3 },
        { zones: after, render: 3 },
        new Set(),
      ).verdict,
    ).toBe("keep");
  });

  it("aucun déplacement en cours → base mise à jour (keep)", () => {
    expect(judge(check(pushedOut), { zones: before, render: 1 }, null, new Set())).toEqual({
      verdict: "keep",
      breaking: [{ code: "required_clipped", block: "actions" }],
    });
  });
});
