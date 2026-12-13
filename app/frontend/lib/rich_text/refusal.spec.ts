import { describe, expect, it } from "vitest";
import { refusalLabel } from "./refusal";

// Revue de code sr-m1 : refus nommé sans langue → libellé seul, aucune exception.
describe("refusalLabel", () => {
  it("nomme le champ et la langue", () => {
    expect(refusalLabel("Texte d'accueil", "fr")).toBe("Texte d'accueil (FR)");
  });

  it("sans langue (absente, nulle ou vide) : le libellé du champ seul, sans lever", () => {
    expect(refusalLabel("Texte d'accueil")).toBe("Texte d'accueil");
    expect(refusalLabel("Texte d'accueil", null)).toBe("Texte d'accueil");
    expect(refusalLabel("Texte d'accueil", "")).toBe("Texte d'accueil");
  });
});
