// Exigences couvertes : ADM-07 (import d'un règlement PDF). Lot du 11/12 (revue de code 14h49 et 15h48, Axionyx 14h51) :
// ZapfDingbats sans table Unicode rend le symbole dessiné, jamais le code ; un code inconnu reste « à vérifier » ; Symbol,
// que pdf.js traduit déjà, n'est jamais touché.
import { describe, expect, it } from "vitest";
import { isUnreadable } from "./extract";
import { isDingbatsFont, symbolicText } from "./symbol_fonts";

describe("ZapfDingbats sans table Unicode", () => {
  it("ramène les codes de la fixture 97 aux symboles dessinés", () => {
    expect(symbolicText("ZapfDingbats", "4 3 l n")).toBe("✔ ✓ ● ■");
  });

  it("reconnaît ZapfDingbats, sous-ensemble compris, et seulement lui", () => {
    expect(["ZapfDingbats", "ABCDEF+ZapfDingbats", "ITCZapfDingbats"].every(isDingbatsFont)).toBe(true);
    expect(["Symbol", "SymbolMT", "Helvetica", ""].some(isDingbatsFont)).toBe(false);
    expect(symbolicText("Helvetica", "4 3 l n")).toBe("4 3 l n");
  });

  it("ne touche jamais Symbol, que pdf.js traduit déjà (± et × seuls, lettres grecques)", () => {
    for (const text of ["±", "×", "°", "÷", "µ", "αβγδπ", "abgdp"])
      expect(symbolicText("Symbol", text)).toBe(text);
  });

  it("laisse tel quel un texte déjà en Unicode (table ToUnicode)", () => {
    expect(symbolicText("ZapfDingbats", "✔ ✓")).toBe("✔ ✓");
  });

  it("un code sans correspondance rend le morceau illisible (« à vérifier »), jamais une lettre", () => {
    const text = symbolicText("ZapfDingbats", "4¡");
    expect(text).toBe("✔�");
    expect(isUnreadable(text)).toBe(true);
  });
});
