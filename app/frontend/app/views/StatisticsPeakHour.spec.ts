// Exigences couvertes : STA-04, CDC §7.5. Contrôle du 28/11 : sur téléphone, « 13 h – 14 h » (heure de
// pointe) passait à la ligne au milieu dans la tuile. Espaces insécables dans les trois langues.
import { describe, expect, it } from "vitest";
import { createAppI18n, SUPPORTED_LOCALES } from "@/lib/i18n";

type Translate = (key: string, named: Record<string, number>) => string;

describe("heure de pointe insécable", () => {
  it.each(SUPPORTED_LOCALES)("%s : aucune espace sécable dans « 13 h – 14 h »", (locale) => {
    const i18n = createAppI18n(locale) as unknown as { global: { t: Translate } };
    const text = i18n.global.t("app.stats.hour_range", { from: 13, to: 14 });
    expect(text).toMatch(/13/);
    expect(text).not.toMatch(/ /); // espace ordinaire : point de coupure
    // Le tiret demi-cadratin est lui-même un point de coupure : joint de part et d'autre (U+2060, gluon de mots).
    expect(text).toMatch(/\u2060–\u2060/);
  });
});
