// Exigences couvertes : V2-14, ADM-14 — garde-fous du Parcours : chaque code du validateur Ruby
// (app/models/journey/validator.rb, `add(:code, détails)`) a sa phrase journey.errors.<code> en FR, DE et EN, et
// chaque phrase cite exactement les détails que le serveur envoie toujours (node, field, value, step, max) ; aucune
// phrase ne cite un détail absent. Lu sur le disque, sans base.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import fr from "@/locales/fr.json";
import de from "@/locales/de.json";
import en from "@/locales/en.json";

const ruby = readFileSync("app/models/journey/validator.rb", "utf8");
const calls = [...ruby.matchAll(/add\(:(\w+)((?:,\s*\w+:[^,)]+(?:\([^)]*\))?)*)\)/g)].map((m) => ({
  code: m[1],
  details: [...m[2].matchAll(/(\w+):/g)].map((d) => d[1]).sort(),
}));
const codes = [...new Set(calls.map((c) => c.code))].sort();
// Détails présents dans TOUS les appels d'un code (seuls ceux-là peuvent être cités sans trou).
const always = (code: string) =>
  calls
    .filter((c) => c.code === code)
    .map((c) => c.details)
    .reduce((a, b) => a.filter((x) => b.includes(x)));
const placeholders = (text: string) => [...text.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort();

describe("journey.errors : parité codes Ruby ↔ phrases du back-office", () => {
  it("le validateur a 28 codes, tous lus", () => {
    expect(codes).toHaveLength(28);
    expect(new Set(calls.flatMap((c) => c.details))).toEqual(
      new Set(["node", "field", "value", "step", "max"]),
    );
  });

  for (const [locale, messages] of Object.entries({ fr, de, en })) {
    const errors = (messages as unknown as { journey: { errors: Record<string, string> } }).journey.errors;
    it(`${locale} : une phrase par code, ni plus ni moins, avec les détails envoyés`, () => {
      expect(Object.keys(errors).sort()).toEqual(codes);
      for (const code of codes) expect(placeholders(errors[code]), `${locale} ${code}`).toEqual(always(code));
    });
  }
});
