import { describe, expect, it } from "vitest";
import { PRODUCT_ID, productLabel } from "./version";

describe("productLabel", () => {
  it("retombe sur l'identifiant technique sans marque", () => {
    expect(productLabel(undefined)).toBe(PRODUCT_ID);
    expect(productLabel("   ")).toBe("seuil");
  });

  it("garde la marque configurée", () => {
    expect(productLabel("Acme Accueil")).toBe("Acme Accueil");
  });
});
