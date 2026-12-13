// Exigences couvertes : ADM-02, ADM-14 (refonte visuelle 27/11, point 21 « rien de technique », tour du CDC) : le champ
// « Clé technique » demandait à l'administrateur d'inventer un identifiant au format [a-z][a-z0-9_]{1,63} (refus du
// navigateur sinon). L'identifiant est maintenant proposé d'après le nom saisi, déjà au bon format.
import { describe, expect, it } from "vitest";
import { internalKeyFrom, INTERNAL_KEY_PATTERN } from "./internalKey";

const valid = (key: string) => new RegExp(`^${INTERNAL_KEY_PATTERN}$`).test(key);

describe("internalKeyFrom", () => {
  it("propose un identifiant au format attendu d'après un nom accentué", () => {
    expect(internalKeyFrom("Numéro de badge")).toBe("numero_de_badge");
    expect(internalKeyFrom("  Société / Entreprise  ")).toBe("societe_entreprise");
    expect(internalKeyFrom("Prestataire Électricité")).toBe("prestataire_electricite");
  });

  it("commence toujours par une lettre et respecte la longueur", () => {
    expect(internalKeyFrom("2e étage")).toBe("k_2e_etage");
    expect(valid(internalKeyFrom("x"))).toBe(true);
    expect(internalKeyFrom("a".repeat(100)).length).toBeLessThanOrEqual(64);
    for (const name of ["Numéro de badge", "2e étage", "x", "Ça marche !", "a".repeat(100)])
      expect(valid(internalKeyFrom(name)), name).toBe(true);
  });

  it("rend une chaîne vide pour un nom vide", () => {
    expect(internalKeyFrom("   ")).toBe("");
  });
});
