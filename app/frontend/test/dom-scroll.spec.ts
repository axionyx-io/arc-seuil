// Témoin de dom-scroll.ts (CI publique export 8 du 12/12) : les méthodes de défilement existent et ne lèvent pas,
// sur un élément HTML, un nœud SVG et la fenêtre.
import { describe, expect, it } from "vitest";

describe("garde de défilement de la suite (dom-scroll)", () => {
  it("fournit scrollIntoView, scrollBy et scrollTo aux éléments HTML et SVG", () => {
    const div = document.createElement("div");
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "g");
    for (const el of [div, svg]) {
      expect(() => el.scrollIntoView({ block: "nearest", behavior: "instant" })).not.toThrow();
      expect(() => el.scrollBy({ top: 10, behavior: "instant" })).not.toThrow();
      expect(() => el.scrollTo({ top: 0 })).not.toThrow();
    }
  });

  it("remplace les bouchons « not implemented » de window.scrollTo et window.scrollBy", () => {
    expect(() => window.scrollTo({ top: 0, left: 0 })).not.toThrow();
    expect(() => window.scrollBy({ top: 10, behavior: "instant" })).not.toThrow();
    expect(window.scrollTo.toString()).not.toContain("not implemented");
  });
});
