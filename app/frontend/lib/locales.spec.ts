import { describe, expect, it } from "vitest";
import { messages, SUPPORTED_LOCALES, isLocale, createAppI18n, localeFromPath } from "./i18n";

function flatten(obj: Record<string, unknown>, prefix = ""): string[] {
  return Object.entries(obj).flatMap(([key, value]) =>
    value && typeof value === "object"
      ? flatten(value as Record<string, unknown>, `${prefix}${key}.`)
      : [`${prefix}${key}`],
  );
}

describe("locales Vue (KIO-02, §7.5)", () => {
  it("portent exactement les mêmes clés dans chaque langue présente (fichiers de app/frontend/locales)", () => {
    const reference = flatten(messages.fr).sort();
    for (const locale of SUPPORTED_LOCALES) {
      expect(flatten(messages[locale]).sort(), `clés de ${locale}`).toEqual(reference);
    }
  });

  it("n'ont aucune valeur vide", () => {
    for (const locale of SUPPORTED_LOCALES) {
      const values = JSON.stringify(messages[locale]);
      expect(values).not.toMatch(/:\s*""/);
    }
  });

  it("retombent sur le français pour une langue inconnue", () => {
    expect(isLocale("xx")).toBe(false); // aucun fichier xx.json (une langue ajoutée par son fichier, KIO-02, devient connue)
    expect(createAppI18n("xx").global.locale.value).toBe("fr");
    expect(createAppI18n("de").global.locale.value).toBe("de");
  });

  // G5 de 9f9e0094 (LOW) : même règle que le serveur (lib/seuil/locales.rb) ; un fichier parasite n'est jamais une langue.
  it("ne prennent pour langue qu'un fichier dont le nom entier est un code de deux lettres", () => {
    const paths = [
      "../locales/it.json",
      "../locales/devise.en.json",
      "../locales/app.json",
      "../locales/fr-CH.json",
      "../locales/EN.json",
    ];
    expect(paths.map(localeFromPath)).toEqual(["it", undefined, undefined, undefined, undefined]);
  });
});
